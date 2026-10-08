package com.relo_ui.views

import android.content.Context
import android.os.Build
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.*
import android.view.inputmethod.*
import android.widget.*
import androidx.lifecycle.*
import androidx.recyclerview.widget.*
import com.relo_ui.core.*
import com.relo_ui.core.layout.LayoutStyle
import com.relo_ui.views.images.*
import com.relo_ui.views.layout.FlexViewGroup
import java.util.WeakHashMap
import kotlinx.serialization.json.*

/** Embeddable View surface. The host owns the session and its final close. */
class RemoteView(context: Context) : FrameLayout(context) {
    private var session: RemoteSession? = null
    private var owner: LifecycleOwner? = null
    private var renderer: Renderer? = null
    private var sizing = RemoteSizing.Content
    private val images = ImageEnvironment(DefaultImageLoader.shared, false)
    var imageLoader: RemoteImageLoader
        get() = images.loader
        set(value) {
            requireMain()
            images.loader = value
            session?.let { renderer?.render(it.graph) }
        }

    private val observer = LifecycleEventObserver { _, event ->
        when (event) {
            Lifecycle.Event.ON_DESTROY -> detach()
            Lifecycle.Event.ON_START -> {
                images.started = true
                renderer?.refreshImages()
            }
            Lifecycle.Event.ON_STOP -> {
                images.started = false
                renderer?.refreshImages()
            }
            else -> Unit
        }
    }
    var theme = RemoteTheme()
        set(value) {
            field = value
            session?.let { renderer?.render(it.graph) }
        }

    fun attach(
        session: RemoteSession,
        owner: LifecycleOwner,
        sizing: RemoteSizing = RemoteSizing.Content,
    ) {
        requireMain()
        if (this.session === session && this.owner === owner) {
            this.sizing = sizing
            return
        }
        if (owner.lifecycle.currentState == Lifecycle.State.DESTROYED)
            throw ReloError("invalidArguments", "Destroyed lifecycle owner")
        detach()
        images.started = owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
        val next = Renderer(this, session, { theme }, images)
        try {
            session.attach(
                this,
                { owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) },
                next::render,
                next::command,
                onClose = { detach() },
            )
        } catch (e: Exception) {
            next.release()
            throw e
        }
        this.session = session
        this.owner = owner
        this.sizing = sizing
        renderer = next
        owner.lifecycle.addObserver(observer)
    }

    fun detach() {
        requireMain()
        owner?.lifecycle?.removeObserver(observer)
        session?.detach(this)
        renderer?.release()
        renderer = null
        session = null
        owner = null
        removeAllViews()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (
            session != null &&
                sizing == RemoteSizing.Viewport &&
                (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.UNSPECIFIED ||
                    MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED)
        )
            throw ReloError("invalidArguments", "Viewport requires bounded dimensions")
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    private fun requireMain() {
        check(Looper.myLooper() == Looper.getMainLooper()) { "RemoteView requires main thread" }
    }
}

private data class EditingSnapshot(val text: String, val start: Int, val end: Int)

private val snapshots = WeakHashMap<RemoteSession, MutableMap<String, EditingSnapshot>>()

private class ReloInput(context: Context, val multiline: Boolean) :
    EditText(context), StatefulStyle {
    override var refreshStyle: (() -> Unit)? = null

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        refreshStyle?.invoke()
    }

    var onCommitted: ((String) -> Unit)? = null
    var patching = false
    private var committed = ""
    private var pending: String? = null

    init {
        isSingleLine = !multiline
        minHeight = dp(48f)
        addTextChangedListener(
            object : TextWatcher {
                override fun beforeTextChanged(
                    s: CharSequence?,
                    start: Int,
                    count: Int,
                    after: Int,
                ) {}

                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}

                override fun afterTextChanged(s: Editable?) {
                    post { commitIfReady() }
                }
            }
        )
    }

    private fun composing() = BaseInputConnection.getComposingSpanStart(text) >= 0

    fun commitIfReady() {
        if (patching || composing()) return
        val next = text.toString()
        if (next != committed) {
            committed = next
            pending = null
            onCommitted?.invoke(next)
        } else
            pending?.let {
                pending = null
                patch(it)
            }
    }

    fun patch(value: String) {
        if (composing()) {
            if (value != committed) pending = value
            return
        }
        if (text.toString() != value) {
            val start = selectionStart.coerceAtLeast(0)
            val end = selectionEnd.coerceAtLeast(0)
            patching = true
            setText(value)
            setSelection(start.coerceAtMost(value.length), end.coerceAtMost(value.length))
            patching = false
        }
        committed = value
    }

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val base = super.onCreateInputConnection(outAttrs) ?: return null
        return object : InputConnectionWrapper(base, false) {
            override fun finishComposingText(): Boolean =
                super.finishComposingText().also { commitIfReady() }

            override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean =
                super.commitText(text, newCursorPosition).also { commitIfReady() }
        }
    }
}

private class InputBox(context: Context, multiline: Boolean) : LinearLayout(context) {
    val label = TextView(context)
    val input = ReloInput(context, multiline)

    init {
        orientation = VERTICAL
        input.id = View.generateViewId()
        label.labelFor = input.id
        addView(label, LayoutParams(-1, -2).apply { bottomMargin = dp(8f) })
        addView(input, LayoutParams(-1, -2))
    }
}

private class ImageEnvironment(var loader: RemoteImageLoader, var started: Boolean)

private class Renderer(
    private val root: ViewGroup,
    private val session: RemoteSession,
    private val theme: () -> RemoteTheme,
    private val images: ImageEnvironment,
    private val shared: MutableMap<String, Entry> = linkedMapOf(),
) {
    private val entries = linkedMapOf<String, Entry>()
    private var retained = emptySet<String>()

    fun render(node: RenderNode) {
        val used = mutableSetOf<String>()
        val view = build(node, used)
        if (root.childCount != 1 || root.getChildAt(0) !== view) {
            (view.parent as? ViewGroup)?.removeView(view)
            root.removeAllViews()
            root.addView(view, ViewGroup.LayoutParams(-1, -2))
        }
        val height = if (node.classes.split(Regex("\\s+")).contains("fill")) -1 else -2
        if (view.layoutParams.height != height) {
            view.layoutParams = view.layoutParams.apply { this.height = height }
        }
        entries.keys.filter { it !in used }.toList().forEach { dispose(it) }
        retained = used
        root.requestLayout()
    }

    private fun emit(id: String, name: String, payload: JsonElement) {
        if (!session.isClosed) session.dispatch(id, name, payload)
    }

    private fun build(node: RenderNode, used: MutableSet<String>): View {
        used += node.id
        val entry =
            entries[node.id]
                ?: create(node).also {
                    entries[node.id] = it
                    shared[node.id] = it
                }
        val view = entry.view
        val enabled = node.props["enabled"]?.jsonPrimitive?.boolean ?: true
        view.isEnabled = enabled
        if (!node.shown && view.visibility != View.GONE) {
            view.clearFocus()
            (view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
                .hideSoftInputFromWindow(view.windowToken, 0)
        }
        view.visibility = if (node.shown) View.VISIBLE else View.GONE
        view.importantForAccessibility =
            if (node.shown) View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
            else View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        applyStyle(view, node, theme())
        val label = node.props["label"]?.jsonPrimitive?.content
        val hint = node.props["accessibilityHint"]?.jsonPrimitive?.content
        if (
            (label != null || hint != null || entry.native == null) &&
                (view !is ViewGroup ||
                    node.type !in setOf("View", "Row", "Column", "Overlay", "Scroll", "List"))
        )
            view.contentDescription = listOfNotNull(label, hint).joinToString(". ").ifEmpty { null }
        when (node.type) {
            "Scroll" -> {
                if (view is PagedHorizontalScrollView) {
                    view.onPageChange = { index, count ->
                        emit(node.id, "pageChange", buildJsonObject {
                            put("index", index)
                            put("count", count)
                        })
                    }
                    view.paging = node.props["paging"]?.jsonPrimitive?.boolean == true
                    view.boundPage = node.props["page"]?.jsonPrimitive?.int
                }
            }
            "Text" -> {
                val text = view as TextView
                val value = node.props.getValue("text").jsonPrimitive.content
                if (text.text.toString() != value) text.text = value
                text.maxLines = node.props["maxLines"]?.jsonPrimitive?.int ?: Int.MAX_VALUE
            }
            "Button" -> {
                val button = view as Button
                button.text = node.props.getValue("title").jsonPrimitive.content
                button.isAllCaps = false
                button.minHeight = button.dp(48f)
                button.setOnClickListener { emit(node.id, "press", JsonObject(emptyMap())) }
            }
            "Pressable" -> {
                view.minimumWidth = view.dp(48f)
                view.minimumHeight = view.dp(48f)
                view.isClickable = enabled
                view.isFocusable = enabled
                (view as ViewGroup).descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
                view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
                view.setOnClickListener { emit(node.id, "press", JsonObject(emptyMap())) }
                view.contentDescription = label
            }
            "Icon" -> {
                val icon = view as TextView
                icon.text = mapOf("search" to "⌕", "heart" to "♡", "heart.fill" to "♥", "suitcase" to "▣", "ski" to "⛷", "gift" to "▣", "tag" to "◆", "news" to "▤", "shield" to "⬟", "bell" to "♟", "menu" to "☰", "back" to "‹", "more" to "•••", "check" to "✓", "star" to "★", "circle" to "●", "person" to "●")[node.props.getValue("name").jsonPrimitive.content] ?: "?"
                icon.textSize = 20f
                icon.gravity = android.view.Gravity.CENTER
                icon.contentDescription = label
                icon.importantForAccessibility = if (label.isNullOrBlank()) View.IMPORTANT_FOR_ACCESSIBILITY_NO else View.IMPORTANT_FOR_ACCESSIBILITY_YES
            }
            "Toggle" -> {
                val toggle = view as Switch
                toggle.setOnCheckedChangeListener(null)
                toggle.text = label ?: ""
                toggle.isChecked = node.props["value"]?.jsonPrimitive?.boolean ?: false
                toggle.minHeight = toggle.dp(48f)
                toggle.setOnCheckedChangeListener { _, checked ->
                    emit(node.id, "change", buildJsonObject { put("value", checked) })
                }
            }
            "TextField",
            "TextArea" -> {
                val box = view as InputBox
                val input = box.input
                box.label.text = label ?: ""
                box.label.visibility = if (label == null) View.GONE else View.VISIBLE
                box.contentDescription = null
                input.contentDescription =
                    listOfNotNull(label, hint).joinToString(". ").ifEmpty { null }
                input.isEnabled = enabled
                val secure = node.props["secure"]?.jsonPrimitive?.boolean ?: false
                val keyboard = node.props["keyboard"]?.jsonPrimitive?.content ?: "default"
                val inputType =
                    when (keyboard) {
                        "email" ->
                            InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
                        "phone" -> InputType.TYPE_CLASS_PHONE
                        "number" -> InputType.TYPE_CLASS_NUMBER
                        "decimal" ->
                            InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
                        else -> InputType.TYPE_CLASS_TEXT
                    } or
                        (if (node.type == "TextArea") InputType.TYPE_TEXT_FLAG_MULTI_LINE else 0) or
                        (if (secure) InputType.TYPE_TEXT_VARIATION_PASSWORD else 0)
                if (input.inputType != inputType) input.inputType = inputType
                if (Build.VERSION.SDK_INT >= 26) {
                    val content = node.props["contentType"]?.jsonPrimitive?.content ?: "none"
                    val autofill =
                        when (content) {
                            "name" -> View.AUTOFILL_HINT_NAME
                            "email" -> View.AUTOFILL_HINT_EMAIL_ADDRESS
                            "username" -> View.AUTOFILL_HINT_USERNAME
                            "password",
                            "newPassword" -> View.AUTOFILL_HINT_PASSWORD
                            "oneTimeCode" -> "smsOTPCode"
                            else -> null
                        }
                    if (autofill != null) input.setAutofillHints(autofill)
                    else input.setAutofillHints(null)
                }
                val value = node.props["value"]?.jsonPrimitive?.content ?: ""
                input.onCommitted = { text ->
                    emit(node.id, "change", buildJsonObject { put("value", text) })
                }
                input.patch(value)
                if (entry.node == null && !secure)
                    snapshots[session]
                        ?.get(node.id)
                        ?.takeIf { it.text == value }
                        ?.let {
                            input.setSelection(
                                it.start.coerceIn(0, value.length),
                                it.end.coerceIn(0, value.length),
                            )
                        }
                val error =
                    node.props["validationMessage"]
                        ?.takeIf { it != JsonNull }
                        ?.jsonPrimitive
                        ?.content
                        ?.takeIf { it.isNotEmpty() }
                if (input.error?.toString() != error) input.error = error
                if (node.type == "TextField")
                    input.setOnEditorActionListener { _, action, _ ->
                        if (
                            action in
                                setOf(
                                    EditorInfo.IME_ACTION_DONE,
                                    EditorInfo.IME_ACTION_GO,
                                    EditorInfo.IME_ACTION_SEND,
                                )
                        ) {
                            BaseInputConnection.removeComposingSpans(input.text)
                            input.commitIfReady()
                            emit(
                                node.id,
                                "submit",
                                buildJsonObject { put("value", input.text.toString()) },
                            )
                            true
                        } else false
                    }
                applyStyle(box.label, node.copy(classes = "font-caption text-secondary"), theme())
                applyStyle(input, node, theme())
            }
            "Progress" -> {
                view.contentDescription = label ?: "Loading"
            }
            "Divider" -> {
                view.setBackgroundColor(theme().color(view.context, "separator"))
                view.minimumHeight = view.dp(1f)
            }
            "Image" -> {
                val image = view as ImageView
                image.contentDescription = label
                image.scaleType =
                    if (node.props["fit"]?.jsonPrimitive?.content == "cover")
                        ImageView.ScaleType.CENTER_CROP
                    else ImageView.ScaleType.FIT_CENTER
                image.importantForAccessibility =
                    if (label.isNullOrBlank()) View.IMPORTANT_FOR_ACCESSIBILITY_NO
                    else View.IMPORTANT_FOR_ACCESSIBILITY_YES
                (image as RemoteImageView).bind(
                    node.props.getValue("source").jsonPrimitive.content,
                    images.loader,
                    images.started,
                )
            }
            "List" -> {
                (entry.list!!).update(node.children)
            }
            else ->
                if (
                    entry.native != null &&
                        (entry.node?.props != node.props || entry.node?.decoded != node.decoded)
                )
                    entry.native.update(node.decoded!!)
        }
        if (node.type in setOf("View", "Row", "Column", "Overlay", "Scroll", "Pressable")) {
            val group = view as ViewGroup
            val children = node.children.map { build(it, used) }
            for (index in group.childCount - 1 downTo 0) if (group.getChildAt(index) !in children)
                group.removeViewAt(index)
            children.forEachIndexed { index, child ->
                val childNode = node.children[index]
                val tokens = childNode.classes.split(Regex("\\s+"))
                val flex = "flex-1" in tokens
                val fill = "fill" in tokens
                val lp =
                    when (group) {
                        is FlexViewGroup ->
                            FlexViewGroup.Params(LayoutStyle.parse(childNode.classes))
                        is ScrollView -> FrameLayout.LayoutParams(-1, -2)
                        is HorizontalScrollView -> FrameLayout.LayoutParams(-2, -1)
                        else ->
                            FrameLayout.LayoutParams(
                                if (fill || flex) -1 else if (node.type == "Overlay") -2 else -1,
                                if (fill || flex) -1 else -2,
                            )
                    }
                if (child.parent !== group) {
                    (child.parent as? ViewGroup)?.removeView(child)
                    group.addView(child, index, lp)
                } else {
                    if (group.indexOfChild(child) != index) {
                        group.removeView(child)
                        group.addView(child, index)
                    }
                    child.layoutParams = lp
                }
            }
            if (group is FlexViewGroup) group.style = LayoutStyle.parse(node.classes)
        }
        entry.node = node
        return view
    }

    private fun create(node: RenderNode): Entry {
        val context = root.context
        val factory = session.nativeAdapter(node.type) as? ViewFactory
        val native = factory?.create(context) { name, payload -> emit(node.id, name, payload) }
        val view =
            native?.view
                ?: when (node.type) {
                    "Column" -> FlexViewGroup(context, false)
                    "Row" -> FlexViewGroup(context, true)
                    "View",
                    "Overlay",
                    "Pressable" -> FrameLayout(context)
                    "Scroll" ->
                        if (node.props["axis"]?.jsonPrimitive?.content == "horizontal")
                            PagedHorizontalScrollView(context)
                        else ScrollView(context)
                    "Text" -> TextView(context)
                    "Button" -> StyledButton(context)
                    "Toggle" -> StyledSwitch(context)
                    "TextField",
                    "TextArea" -> InputBox(context, node.type == "TextArea")
                    "Progress" -> ProgressBar(context).apply { isIndeterminate = true }
                    "Divider" -> View(context)
                    "Image" -> RemoteImageView(context)
                    "Icon" -> TextView(context)
                    "List" ->
                        RecyclerView(context).apply {
                            layoutManager = LinearLayoutManager(context)
                            itemAnimator = null
                        }
                    else ->
                        throw ReloError("invalidArguments", "Missing View adapter: ${node.type}")
                }
        return Entry(view, native, factory).also {
            if (view is RecyclerView) {
                it.list = Rows(view, session, theme, images, shared)
                view.adapter = it.list
            }
        }
    }

    private fun dispose(id: String) {
        val e = entries.remove(id) ?: return
        e.node?.let { n ->
            if (e.view is InputBox && n.props["secure"] != JsonPrimitive(true)) {
                val input = e.view.input
                val map = snapshots.getOrPut(session) { linkedMapOf() }
                if (map.size >= 128) map.remove(map.keys.first())
                map[id] =
                    EditingSnapshot(
                        n.props["value"]?.jsonPrimitive?.content ?: "",
                        input.selectionStart,
                        input.selectionEnd,
                    )
            }
        }
        (e.view as? RemoteImageView)?.release()
        (e.view as? PagedHorizontalScrollView)?.release()
        e.list?.release()
        e.native?.release()
        if (e.view is InputBox) e.view.input.onCommitted = null
        (e.view.parent as? ViewGroup)?.removeView(e.view)
        if (shared[id] === e) shared.remove(id)
    }

    fun refreshImages() {
        shared.values.forEach { (it.view as? RemoteImageView)?.setStarted(images.started) }
    }

    fun release() {
        entries.keys.toList().forEach(::dispose)
        root.removeAllViews()
    }

    suspend fun command(id: String, name: String, payload: JsonElement): JsonElement {
        val entry = shared[id] ?: throw ReloError("missingRef", "Ref is not materialized")
        val view = entry.view
        if (!view.isShown || !view.isEnabled)
            throw ReloError("missingRef", "Ref is hidden or disabled")
        if (entry.native != null) return entry.factory!!.command(entry.native, name, payload)
        when (name) {
            "focus" -> {
                val input =
                    (view as? InputBox)?.input ?: throw ReloError("missingRef", "Not editable")
                input.requestFocus()
                (view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
                    .showSoftInput(input, InputMethodManager.SHOW_IMPLICIT)
            }
            "blur" -> {
                view.clearFocus()
                (view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
                    .hideSoftInputFromWindow(view.windowToken, 0)
            }
            "scrollTo" -> {
                val args =
                    payload as? JsonObject
                        ?: throw ReloError("invalidArguments", "Expected scroll coordinates")
                if (args.keys.any { it !in setOf("x", "y") })
                    throw ReloError("invalidArguments", "Unknown scroll argument")
                fun coordinate(n: String): Int {
                    val v = args[n]?.jsonPrimitive?.double ?: 0.0
                    if (!v.isFinite() || v < 0 || v > 1_000_000)
                        throw ReloError("invalidArguments", "Invalid scroll coordinate")
                    return view.dp(v.toFloat())
                }
                if (view is PagedHorizontalScrollView && view.paging)
                    view.scrollToPageNear(coordinate("x"))
                else view.scrollTo(coordinate("x"), coordinate("y"))
            }
            else -> throw ReloError("missingRef", "Unsupported command")
        }
        return JsonObject(emptyMap())
    }
}

private class Entry(
    val view: View,
    val native: NativeViewAdapter<Any>?,
    val factory: ViewFactory?,
) {
    var node: RenderNode? = null
    var list: Rows? = null
}

private class Rows(
    private val view: RecyclerView,
    private val session: RemoteSession,
    private val theme: () -> RemoteTheme,
    private val images: ImageEnvironment,
    private val shared: MutableMap<String, Entry>,
) : RecyclerView.Adapter<Rows.Holder>() {
    private var nodes = emptyList<RenderNode>()
    private val ids = mutableMapOf<String, Long>()
    private var next = 0L
    private val holders = mutableSetOf<Holder>()

    init {
        setHasStableIds(true)
        stateRestorationPolicy = StateRestorationPolicy.PREVENT_WHEN_EMPTY
    }

    class Holder(val box: FrameLayout) : RecyclerView.ViewHolder(box) {
        var renderer: Renderer? = null
        var id: String? = null
    }

    override fun getItemCount() = nodes.size

    override fun getItemId(position: Int) = ids.getValue(nodes[position].id)

    override fun onCreateViewHolder(parent: ViewGroup, type: Int) =
        Holder(
                FrameLayout(parent.context).apply {
                    layoutParams = RecyclerView.LayoutParams(-1, -2)
                }
            )
            .also { holders += it }

    override fun onBindViewHolder(holder: Holder, position: Int) {
        val node = nodes[position]
        if (holder.id != node.id) {
            holder.renderer?.release()
            holder.renderer = Renderer(holder.box, session, theme, images, shared)
            holder.id = node.id
        }
        holder.renderer!!.render(node)
    }

    override fun onViewRecycled(holder: Holder) {
        holder.renderer?.release()
        holder.renderer = null
        holder.id = null
    }

    fun update(nextNodes: List<RenderNode>) {
        val old = nodes
        nextNodes.forEach { ids.getOrPut(it.id) { next++ } }
        val diff =
            DiffUtil.calculateDiff(
                object : DiffUtil.Callback() {
                    override fun getOldListSize() = old.size

                    override fun getNewListSize() = nextNodes.size

                    override fun areItemsTheSame(a: Int, b: Int) = old[a].id == nextNodes[b].id

                    override fun areContentsTheSame(a: Int, b: Int) = old[a] == nextNodes[b]
                }
            )
        nodes = nextNodes
        diff.dispatchUpdatesTo(this)
        ids.keys.retainAll(nextNodes.map { it.id }.toSet())
    }

    fun release() {
        holders.forEach {
            it.renderer?.release()
            it.renderer = null
        }
        holders.clear()
        view.adapter = null
    }
}
