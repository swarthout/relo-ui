package com.relo_ui.views

import android.content.Context
import android.os.Build
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.ClickableSpan
import android.text.style.StyleSpan
import android.text.style.TypefaceSpan
import android.text.TextWatcher
import android.view.*
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.*
import android.widget.*
import androidx.core.view.ViewCompat
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat
import androidx.lifecycle.*
import androidx.recyclerview.widget.*
import com.relo_ui.core.*
import com.relo_ui.core.layout.LayoutStyle
import com.relo_ui.views.images.*
import com.relo_ui.views.layout.FlexViewGroup
import com.relo_ui.views.layout.PresentationLayout
import com.relo_ui.internal.rust.NativeLayoutSource
import com.relo_ui.internal.rust.NativeLayoutPaging
import com.relo_ui.views.layout.PresentationWidget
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

    private val motionObserver=object:android.database.ContentObserver(android.os.Handler(Looper.getMainLooper())){override fun onChange(selfChange:Boolean){session?.let {renderer?.refreshMotion()}}}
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
        context.contentResolver.registerContentObserver(android.provider.Settings.Global.getUriFor(android.provider.Settings.Global.ANIMATOR_DURATION_SCALE),false,motionObserver)
        owner.lifecycle.addObserver(observer)
    }

    fun detach() {
        requireMain()
        owner?.lifecycle?.removeObserver(observer)
        session?.detach(this)
        context.contentResolver.unregisterContentObserver(motionObserver)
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
        renderer?.measureShared(widthMeasureSpec, heightMeasureSpec, sizing == RemoteSizing.Viewport)?.let {
            setMeasuredDimension(it.first, it.second)
            return
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }
    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        if (renderer?.layoutShared() == true) return
        super.onLayout(changed, left, top, right, bottom)
    }

    private fun requireMain() {
        check(Looper.myLooper() == Looper.getMainLooper()) { "RemoteView requires main thread" }
    }
}

private data class EditingSnapshot(val text: String, val start: Int, val end: Int)

private val snapshots = WeakHashMap<RemoteSession, MutableMap<String, EditingSnapshot>>()

// Framework widget: the renderer also supports hosts without an AppCompat theme.
@android.annotation.SuppressLint("AppCompatCustomView")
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
    private val motionCoordinator:MotionCoordinator=MotionCoordinator(),
    private val presenceOnMount:Boolean=true,
    private val mounts:MountPlan=MountPlan(),
    private val ownsMounts:Boolean=true,
) {
    private val presentation = PresentationLayout()
    private val portalLayouts = mutableMapOf<String, PresentationLayout>()
    private val nativeEntries = mutableSetOf<Entry>()
    private val layoutEntries = mutableSetOf<Entry>()
    private fun invalidateNativeGeometry() {
        for (entry in nativeEntries) if (entry.view.isLayoutRequested) entry.invalidateGeometry()
    }
    private var rootID: String? = null
    fun measureShared(width: Int, height: Int, viewport: Boolean = false): Pair<Int, Int>? {
        val owner = presentation
        invalidateNativeGeometry()
        val widget = entries[rootID] ?: return null
        widget.rootDirection = root.layoutDirection
        val boundedHeight = if (viewport && View.MeasureSpec.getMode(height) != View.MeasureSpec.UNSPECIFIED) View.MeasureSpec.getSize(height) else null
        return owner.measure(widget, maxOf(0, View.MeasureSpec.getSize(width) - root.paddingLeft - root.paddingRight), boundedHeight?.let { maxOf(0, it - root.paddingTop - root.paddingBottom) }).let {
            (it.first + root.paddingLeft + root.paddingRight) to (it.second + root.paddingTop + root.paddingBottom)
        }
    }
    fun layoutShared(): Boolean {
        val owner = presentation
        owner.layout()
        if (root.childCount > 0) {
            val child = root.getChildAt(0)
            child.offsetLeftAndRight(root.paddingLeft - child.left)
            child.offsetTopAndBottom(root.paddingTop - child.top)
        }
        return true
    }
    private val entries = linkedMapOf<String, Entry>()
    private val ghosts=linkedMapOf<String,Pair<MotionPresentation,android.graphics.Bitmap>>()
    private var lastMotionEpoch=session.motionEpoch
    private var suppressPresence=session.hasPresented||!presenceOnMount
    private var tableInfo = emptyMap<String, Triple<Int,Int,Boolean>>()
    private var tableRevision = 0L
    private var tableSizes = emptyMap<String,Pair<Int,Int>>()
    private val lightThemes = java.util.IdentityHashMap<DocumentTheme, RemoteTheme>()
    private val darkThemes = java.util.IdentityHashMap<DocumentTheme, RemoteTheme>()

    fun refreshMotion(){entries.values.forEach {it.renderContext=null};clearGhosts();render(session.graph)}
    fun render(node: RenderNode) {
        try {
            renderGraph(node)
        } finally {
            // Widget style callbacks keep their resolved values. The temporary
            // lookup retains neither contexts nor historical theme snapshots.
            lightThemes.clear()
            darkThemes.clear()
        }
    }

    private fun scopedTheme(context: Context, document: DocumentTheme): RemoteTheme {
        val dark = context.resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        val cache = if (dark) darkThemes else lightThemes
        return cache[document] ?: theme().merging(context, document).also { cache[document] = it }
    }

    private fun renderGraph(node: RenderNode) {
        rootID = node.id
        if(ownsMounts)mounts.update(session,node,false)
        val replaceMounts=mounts.replaced
        if(lastMotionEpoch!=session.motionEpoch){lastMotionEpoch=session.motionEpoch;suppressPresence=true;motionCoordinator.cancelTextTransitions();entries.values.forEach {it.motion?.release();it.motion=null;it.renderContext=null};clearGhosts()}
        if(session.motionPolicy!=MotionPolicy.System){clearGhosts();motionCoordinator.cancelTextTransitions()}
        val textCaptures=captureTextLayouts(node)
        if(entries[node.id]?.node?.revision!=node.revision){
            var continuous=false
            fun expanding(n:RenderNode){val old=entries[n.id];if(old!=null&&(old.motion?.plan?.mask?:0) and 192!=0&&(old.node?.shown!=n.shown||old.node?.classes!=n.classes))continuous=true;n.children.forEach(::expanding)}
            expanding(node);if(!continuous)entries.values.forEach {it.motion?.prepareLayout()}
        }
        val removed=mounts.retired.filter {it in entries}.toSet()
        for(id in removed)if(!replaceMounts&&removed.none {id.startsWith(it+"/")})makeExit(id)
        removed.forEach(::dispose)
        val cells=linkedMapOf<String,Triple<Int,Int,Boolean>>();val sizes=linkedMapOf<String,Pair<Int,Int>>()
        fun elements(n:RenderNode,semantics:Set<String>):List<RenderNode> = if(n.props.string("semantics") in semantics)listOf(n)else n.children.flatMap {elements(it,semantics)}
        fun tables(n:RenderNode){if(n.props.string("semantics")=="table"){val rows=n.children.flatMap {elements(it,setOf("row"))};rows.forEachIndexed {row, r->r.children.flatMap {elements(it,setOf("cell","columnHeader","rowHeader"))}.forEachIndexed {column,c->cells[c.id]=Triple(row,column,c.props.string("semantics")!="cell")}};sizes[n.id]=rows.size to n.props.number("columns",3.0).toInt()};n.children.forEach(::tables)}
        tables(node);if(tableInfo!=cells||tableSizes!=sizes)tableRevision++;tableInfo=cells;tableSizes=sizes
        val used = mutableSetOf<String>()
        val view = build(node, used)
        if (root.childCount != 1 || root.getChildAt(0) !== view) {
            (view.parent as? ViewGroup)?.removeView(view)
            root.removeAllViews()
            root.addView(view, ViewGroup.LayoutParams(-1, -2))
        }
        val height = if (node.classes.split(classWhitespace).contains("fill")) -1 else -2
        if (view.layoutParams.height != height) {
            view.layoutParams = view.layoutParams.apply { this.height = height }
        }
        for(entry in entries.values){val target=entry.node?.labelTarget?.let {shared[it]?.view};if(target!=null){val editor=(target as? InputBox)?.input?:target;entry.view.labelFor=editor.id;entry.view.setOnClickListener {editor.requestFocus();(editor.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).showSoftInput(editor,InputMethodManager.SHOW_IMPLICIT)}}}
        for(entry in entries.values)entry.motion?.let {p->
            val revision=entry.node?.revision?:0L
            if(!p.foregroundNeedsUpdate(revision))return@let
            val recipients=ArrayList<View>()
            fun collectForeground(n:RenderNode,first:Boolean){if(!first&&n.classes.split(classWhitespace).any {it.substringAfterLast(':').startsWith("text-")&&it.substringAfterLast(':') !in setOf("text-left","text-center","text-right")})return;entries[n.id]?.view?.let {v->recipients+=if(v is InputBox)v.input else v};n.children.forEach {collectForeground(it,false)}}
            entry.node?.let {collectForeground(it,true)};p.foregroundRecipients(recipients,revision);p.paint(motionCoordinator.now())
        }
        root.requestLayout()
        if(textCaptures.isNotEmpty())prepareTextDestinations(textCaptures)
        suppressPresence=false
    }

    private fun captureTextLayouts(graph:RenderNode):List<TextLayoutCapture>{
        if(session.motionPolicy!=MotionPolicy.System||!images.started)return emptyList()
        val labels=linkedSetOf<ReflowTextView>()
        fun collect(node:RenderNode){(entries[node.id]?.view as? ReflowTextView)?.let {labels+=it};node.children.forEach(::collect)}
        fun changed(node:RenderNode){val old=entries[node.id];if(old?.motion?.policyAllowed==true&&old.motion?.plan?.disabled!=true&&(old.motion?.plan?.mask?:0) and 192!=0&&old.node?.revision!=node.revision)old.node?.let(::collect);node.children.forEach(::changed)}
        changed(graph)
        val captures=ArrayList<TextLayoutCapture>();var pixels=0L;val rect=android.graphics.Rect()
        for(view in labels.take(64)){
            if(!view.isShown||!view.getGlobalVisibleRect(rect))continue
            val width=view.crossfade?.width?:view.width;val height=view.crossfade?.height?:view.height
            val cost=width.toLong()*height
            if(cost<=0||cost>1_000_000||pixels+cost>4_000_000)continue
            val bitmap=android.graphics.Bitmap.createBitmap(width,height,android.graphics.Bitmap.Config.ARGB_8888)
            val canvas=android.graphics.Canvas(bitmap)
            view.crossfade?.draw(canvas)?:view.drawNativeText(canvas)
            captures+=TextLayoutCapture(view,bitmap,view.width,view.text.toString(),view.textSize);pixels+=cost
        }
        return captures
    }
    private fun prepareTextDestinations(captures:List<TextLayoutCapture>){
        if(root.width<=0||root.height<=0){captures.forEach {it.bitmap.recycle()};return}
        val saved=entries.values.map {entry->val view=entry.view;Triple(entry,intArrayOf(view.paddingLeft,view.paddingTop,view.paddingRight,view.paddingBottom),(view as? FlexViewGroup)?.style)}
        val width=View.MeasureSpec.makeMeasureSpec(root.width,View.MeasureSpec.EXACTLY)
        val height=View.MeasureSpec.makeMeasureSpec(root.height,View.MeasureSpec.EXACTLY)
        val offsets=saved.mapNotNull {(entry,_,_)->val view=entry.view;if(view is ScrollView||view is HorizontalScrollView)Triple(view,view.scrollX,view.scrollY)else null}
        motionCoordinator.preparingText=true
        for((view,_,_) in offsets){(view as? FollowScrollView)?.preparingTextLayout=true;(view as? PagedHorizontalScrollView)?.preparingTextLayout=true}
        motionCoordinator.targetLayout=true
        for((entry,_,_) in saved){
            val p=entry.motion?:continue;p.measuringNatural=true
            val values=p.layoutTargets
            val density=entry.view.resources.displayMetrics.density
            entry.view.setContentPadding((values[0]*density).toInt(),(values[1]*density).toInt(),(values[2]*density).toInt(),(values[3]*density).toInt())
            (entry.view as? FlexViewGroup)?.let {it.style=it.style.copy(gapX=values[4].toFloat(),gapY=values[5].toFloat())}
            entry.view.forceLayout()
        }
        root.forceLayout();root.measure(width,height);root.layout(root.left,root.top,root.right,root.bottom)
        captures.forEach {motionCoordinator.crossfade(it)}
        for((entry,padding,style) in saved){entry.motion?.measuringNatural=false;entry.view.setPadding(padding[0],padding[1],padding[2],padding[3]);if(style!=null)(entry.view as FlexViewGroup).style=style;entry.view.forceLayout()}
        motionCoordinator.targetLayout=false
        root.forceLayout();root.measure(width,height);root.layout(root.left,root.top,root.right,root.bottom)
        for((view,x,y) in offsets){view.scrollTo(x,y);(view as? FollowScrollView)?.preparingTextLayout=false;(view as? PagedHorizontalScrollView)?.preparingTextLayout=false;view.requestLayout()}
        motionCoordinator.preparingText=false
    }

    private fun emit(id: String, name: String, payload: JsonElement) {
        if(motionCoordinator.preparingText)return
        if (entries[id]?.let {it.node?.shown==false||it.renderContext?.visible==false||it.node?.type=="Popup"&&!it.node!!.props.flag("value")}==true) return
        if (!session.isClosed) session.dispatch(id, name, payload)
    }

    private fun motion(entry:Entry,node:RenderNode,visible:Boolean,theme:RemoteTheme) {
        val view=entry.view
        val states=(if(view.isSelected)1 else 0) or (if(node.props.flag("expanded"))2 else 0) or (if(view.isPressed)4 else 0) or (if(view.hasFocus())8 else 0) or (if(node.props.string("validationMessage").isNotEmpty())16 else 0) or (if(!view.isEnabled)32 else 0)
        val scale=android.provider.Settings.Global.getFloat(root.context.contentResolver,android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,1f)
        motionCoordinator.now();motionCoordinator.scale=if(scale>0)scale.toDouble()else 1.0
        val allow=!suppressPresence&&session.motionPolicy==MotionPolicy.System&&node.theme.motion==MotionPolicy.System&&scale>0&&images.started
        val plan=MotionPlan.compile(node.classes,states,!allow)
        if (plan.mask and 192 != 0 || plan.enterTarget.width != null || plan.enterTarget.height != null || plan.exitTarget.width != null || plan.exitTarget.height != null) layoutEntries += entry else layoutEntries -= entry
        val needs=plan.mask!=0||plan.layout||plan.looping!=0||plan.enter.isNotEmpty()||plan.exit.isNotEmpty()||!plan.transform.contentEquals(doubleArrayOf(0.0,0.0,1.0,1.0,0.0))
        if(needs&&entry.motion==null)entry.motion=MotionPresentation(view,motionCoordinator)
        entry.motion?.let {it.policyAllowed=session.motionPolicy==MotionPolicy.System&&node.theme.motion==MotionPolicy.System&&scale>0&&images.started;it.update(node,plan,theme,allow&&(visible||entry.node?.shown!=node.shown))}
    }
    private fun build(node: RenderNode, used: MutableSet<String>, selection: RenderNode? = null, inherited: String = "", visible: Boolean = true, parentSelected: Boolean = false): View {
        used += node.id
        val entry =
            entries[node.id]
                ?: create(node).also {
                    entries[node.id] = it
                    shared[node.id] = it
                    ghosts.remove(node.id)?.let {ghost->val next=MotionPresentation(it.view,motionCoordinator);ghost.first.handoff(next);it.motion=next;ghost.first.release();root.overlay.remove(ghost.first.view);ghost.second.recycle()}
                }
        entry.materialized = mounts.materialized(node.id)
        entry.presentationIdentity = checkNotNull(mounts.incarnation(node.id))
        val configuration = root.resources.configuration
        val context = RenderContext(selection?.id, selection?.props, inherited, visible, parentSelected, theme(), configuration.uiMode, configuration.fontScale, configuration.layoutDirection, images.started, images.loader, tableRevision,session.motionPolicy)
        if(node.id !in mounts.changed&&entry.node!=null&&entry.renderContext==context) {
            return entry.view
        }
        val view = entry.view
        entry.building=true
        entry.selectionID=selection?.id
        val enabled = node.props["enabled"]?.jsonPrimitive?.boolean ?: true
        val scopedTheme=scopedTheme(view.context,node.theme)
        val selected=if(node.props.containsKey("itemValue")&&selection!=null)if(selection.props.string("mode")=="focus")node.props.flag("selected") else if(selection.props.string("mode")=="multiple")(selection.props["value"] as? JsonArray)?.contains(node.props["itemValue"])==true else selection.props["value"]==node.props["itemValue"] else node.props.flag("selected")||node.type=="Checkable"&&node.props.flag("value")||parentSelected
        view.isSelected=selected
        entry.native?.setVisible(visible&&node.shown&&images.started)
        (view as? FollowScrollView)?.capture()
        view.isEnabled = enabled && visible && node.shown
        if (!node.shown && view.visibility != View.GONE) {
            view.clearFocus()
            (view.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
                .hideSoftInputFromWindow(view.windowToken, 0)
        }
        view.setTag(R.id.relo_layout_part,node.props["part"]?.jsonPrimitive?.content)
        view.visibility = if (node.shown) View.VISIBLE else View.GONE
        view.importantForAccessibility =
            if (node.shown) View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
            else View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        applyStyle(view, node.copy(classes = inherited + " " + node.classes), scopedTheme) { if(!entry.building)motion(entry,node,visible,scopedTheme) }

        val label = node.props["label"]?.jsonPrimitive?.content
        val hint = node.props["accessibilityHint"]?.jsonPrimitive?.content
        if (
            (label != null || hint != null || entry.native == null &&
                (view !is ViewGroup ||
                    node.type !in setOf("View", "Row", "Column", "Overlay", "Scroll", "List")))
        )
            view.contentDescription = listOfNotNull(label, hint).joinToString(". ").ifEmpty { null }
        when (node.type) {
            "Scroll" -> {
                if(view is FollowScrollView){view.follow=node.props.string("follow")=="end";view.onScroll={offset,end,content,viewport->motionCoordinator.refreshLoopViewports();emit(node.id,"scroll",buildJsonObject {put("offset",offset);put("atEnd",end);put("content",content);put("viewport",viewport)})}}
                view.isVerticalScrollBarEnabled=node.props.flag("indicators",true);view.isHorizontalScrollBarEnabled=node.props.flag("indicators",true)
                if (view is PagedHorizontalScrollView) {
                    view.onScroll={offset,end,content,viewport->motionCoordinator.refreshLoopViewports();emit(node.id,"scroll",buildJsonObject {put("offset",offset);put("atEnd",end);put("content",content);put("viewport",viewport)})}
                    view.onPageChange = { index, count ->
                        emit(node.id, "pageChange", buildJsonObject {
                            put("index", index)
                            put("count", count)
                        })
                    }
                    view.viewportPages=node.props.string("pageExtent")=="viewport"
                    view.paging = node.props["paging"]?.jsonPrimitive?.boolean == true
                    view.boundPage = node.props["page"]?.jsonPrimitive?.int
                }
            }
            "Text" -> {
                view.accessibilityLiveRegion=when(node.props.string("live")){"polite"->View.ACCESSIBILITY_LIVE_REGION_POLITE;"assertive"->View.ACCESSIBILITY_LIVE_REGION_ASSERTIVE;else->View.ACCESSIBILITY_LIVE_REGION_NONE}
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
            "Pressable", "Checkable" -> {
                view.minimumWidth = view.dp(48f)
                view.minimumHeight = view.dp(48f)
                view.isClickable = enabled
                fun options(n:RenderNode):List<RenderNode> = (if(n.props.containsKey("itemValue")&&n.props.flag("enabled",true)&&n.shown)listOf(n)else emptyList())+n.children.flatMap(::options)
                val focused=selection?.let {group->shared.values.firstOrNull {it.selectionID==group.id&&it.view.isFocused}?.node?.id}
                val preferred=focused?:selection?.let {group->val choices=options(group);choices.firstOrNull {it.props["itemValue"]==group.props["value"]}?.id?:choices.firstOrNull()?.id}
                view.isFocusable = enabled && (selection==null||preferred==node.id)
                view.isFocusableInTouchMode=view.isFocusable
                (view as ViewGroup).descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
                view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
                view.setOnClickListener {
                    if(node.type=="Checkable") emit(node.id,"change",buildJsonObject {put("value",!node.props.flag("value"))})
                    else {emit(node.id,"press",JsonObject(emptyMap()));if(selection!=null&&node.props.containsKey("itemValue")){val value=node.props.getValue("itemValue");if(selection.props.string("mode")=="focus"){emit(selection.id,"activate",buildJsonObject {put("value",value);put("label",node.props["label"]?:JsonPrimitive(""))});return@setOnClickListener};val next=if(selection.props.string("mode")=="multiple"){val values=(selection.props["value"] as? JsonArray)?.toMutableList()?:mutableListOf();if(value in values)values.remove(value)else values.add(value);JsonArray(values)}else value;emit(selection.id,"change",buildJsonObject {put("value",next)})}}
                }
                view.setOnKeyListener { _,key,event ->
                    if(event.action!=KeyEvent.ACTION_DOWN||selection==null)false else {
                        fun members(n:RenderNode):List<RenderNode> = if(n!==selection&&n.type=="SelectionGroup")emptyList()else (if((n.props.containsKey("itemValue")||selection.props.string("mode")=="focus"&&n.type=="Checkable")&&n.props.flag("enabled",true)&&n.shown)listOf(n)else emptyList())+n.children.flatMap(::members)
                        val rows=members(selection);val index=rows.indexOfFirst {it.id==node.id};val grid=selection.props.string("orientation")=="grid";val horizontal=selection.props.string("orientation","horizontal")=="horizontal"||grid;val rtl=view.layoutDirection==View.LAYOUT_DIRECTION_RTL
                        val direction=when(key){KeyEvent.KEYCODE_DPAD_RIGHT->if(horizontal)if(rtl)-1 else 1 else 0;KeyEvent.KEYCODE_DPAD_LEFT->if(horizontal)if(rtl)1 else -1 else 0;KeyEvent.KEYCODE_DPAD_DOWN->if(grid)selection.props.number("columns",1.0).toInt()else if(!horizontal)1 else 0;KeyEvent.KEYCODE_DPAD_UP->if(grid)-selection.props.number("columns",1.0).toInt()else if(!horizontal)-1 else 0;else->0}
                        val destination=when{rows.isEmpty()->null;key==KeyEvent.KEYCODE_MOVE_HOME->rows.first();key==KeyEvent.KEYCODE_MOVE_END->rows.last();direction!=0&&index>=0->rows[(index+direction+rows.size)%rows.size];event.unicodeChar>32->{val character=event.unicodeChar.toChar().toString();(rows.drop(index+1)+rows.take(index+1)).firstOrNull {it.props.string("label").startsWith(character,true)}};else->null}
                        if(destination==null)false else {shared.values.filter {it.selectionID==selection.id}.forEach {it.view.isFocusable=it.node?.id==destination.id;it.view.isFocusableInTouchMode=it.view.isFocusable};shared[destination.id]?.view?.requestFocus();if(selection.props.string("activation","automatic")=="automatic"&&selection.props.string("mode")!="focus")emit(selection.id,"change",buildJsonObject {put("value",destination.props.getValue("itemValue"))});true}
                    }
                }
                view.contentDescription = label
            }
            "Icon" -> {
                if(view is PathIconView) { view.update(node); view.contentDescription=label; view.importantForAccessibility=if(label.isNullOrBlank())View.IMPORTANT_FOR_ACCESSIBILITY_NO else View.IMPORTANT_FOR_ACCESSIBILITY_YES } else {
                val icon = view as TextView
                icon.text = mapOf("search" to "⌕", "heart" to "♡", "heart.fill" to "♥", "suitcase" to "▣", "ski" to "⛷", "gift" to "▣", "tag" to "◆", "news" to "▤", "shield" to "⬟", "bell" to "♟", "menu" to "☰", "back" to "‹", "more" to "•••", "check" to "✓", "star" to "★", "circle" to "●", "person" to "●")[node.props.getValue("name").jsonPrimitive.content] ?: "?"
                icon.textSize = 20f
                icon.gravity = android.view.Gravity.CENTER
                icon.contentDescription = label
                icon.importantForAccessibility = if (label.isNullOrBlank()) View.IMPORTANT_FOR_ACCESSIBILITY_NO else View.IMPORTANT_FOR_ACCESSIBILITY_YES
                }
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
                box.label.visibility = if (label.isNullOrEmpty() || node.props.string("presentation")=="editor") View.GONE else View.VISIBLE
                box.contentDescription = null
                input.contentDescription =
                    listOfNotNull(label, hint).joinToString(". ").ifEmpty { null }
                input.isEnabled = enabled
                input.hint=node.props.string("placeholder")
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
                        (if (secure) InputType.TYPE_TEXT_VARIATION_PASSWORD else 0) or (if(!node.props.flag("autocorrect",true))InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS else 0)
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
                applyStyle(box.label, node.copy(classes = "font-caption text-secondary"), scopedTheme)
                applyStyle(input, node.copy(classes=inherited + " " + node.classes), scopedTheme)
            }
            "Scrollbar" -> { (view as ScrollbarView).update(node.props);view.color=scopedTheme.color(view.context,"rc-border");view.change={value->emit(node.id,"change",buildJsonObject {put("value",value)})} }
            "Range" -> { (view as RangeView).update(node.props);view.change={value->emit(node.id,"change",buildJsonObject {put("value",value)})} }
            "Meter" -> { val meter=view as ProgressBar;meter.isIndeterminate=node.props["value"]==null||node.props["value"]==JsonNull;meter.max=10000;if(!meter.isIndeterminate)meter.progress=((node.props.number("value")-node.props.number("min"))/(node.props.number("max",100.0)-node.props.number("min"))*10000).toInt();meter.progressTintList=android.content.res.ColorStateList.valueOf(scopedTheme.color(view.context,"rc-primary")) }
            "Grid" -> { (view as EqualGrid).columns=node.props.number("columns",1.0).toInt();view.gap=view.dp(node.props.number("gap",LayoutStyle.parse(node.classes).gapX.toDouble()).toFloat()) }
            "Split" -> { (view as SplitView).props=node.props;view.change={value->emit(node.id,"change",buildJsonObject {put("value",value)})} }
            "Popup" -> { (view as PopupHost).requestDetent={index->emit(node.id,"detentChange",buildJsonObject {put("value",index)})};view.anchor=node.presentationAnchor?.let {shared[it]?.view};view.requestClose={emit(node.id,"change",buildJsonObject {put("value",false)})};view.update(node.props) }
            "Direction" -> {view.layoutDirection=if(node.props.string("value")=="rtl")View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR}
            "Gesture" -> { (view as GestureView).update(node.props);view.gesture={phase,x,y->emit(node.id,"gesture",buildJsonObject {put("phase",phase);put("x",x);put("y",y)})} }
            "RichText" -> {val text=view as TextView;val builder=SpannableStringBuilder();val runs=(node.props["runs"] as? JsonArray)?.takeIf {it.isNotEmpty()}?:JsonArray(listOf(buildJsonObject {put("text",node.props["text"]?:JsonPrimitive(""))}));for(run in runs){val record=run.jsonObject;val start=builder.length;builder.append(record.string("text"));val end=builder.length;if(record.flag("bold")||record.flag("italic"))builder.setSpan(StyleSpan(if(record.flag("bold"))android.graphics.Typeface.BOLD else android.graphics.Typeface.ITALIC),start,end,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);if(record.flag("code"))builder.setSpan(TypefaceSpan("monospace"),start,end,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);record["url"]?.let {url->builder.setSpan(object:ClickableSpan(){override fun onClick(widget:View){emit(node.id,"link",buildJsonObject {put("url",url)})}},start,end,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)}};text.text=builder;text.movementMethod=android.text.method.LinkMovementMethod.getInstance()}
            "Progress" -> {
                view.contentDescription = label ?: "Loading"
            }
            "Divider" -> {
                if(node.classes.split(classWhitespace).none {it.startsWith("bg-")})view.setBackgroundColor(scopedTheme.color(view.context, "separator"))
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
                (image as RemoteImageView).drawPlaceholder=node.props.string("placeholder")!="none"
                image.onLoad={success->emit(node.id,"load",buildJsonObject {put("success",success)})}
                image.bind(
                    node.props.getValue("source").jsonPrimitive.content,
                    images.loader,
                    images.started,
                )
            }
            "List" -> {
                (entry.list!!).update(node.children)
            }
            else -> Unit
        }
        if (node.type in setOf("View", "Row", "Column", "Overlay", "Scroll", "Pressable", "Theme", "Direction", "Grid", "Popup", "Checkable", "SelectionGroup", "Gesture", "Split") || entry.native is NativeContainerViewAdapter<*>) {
            val group = (entry.native as? NativeContainerViewAdapter<*>)?.childContainer ?: (view as? PopupHost)?.childrenHost ?: view as ViewGroup
            val inheritedStyle=(inherited+" "+node.classes).split(classWhitespace).filter {it.startsWith("text-")||it.startsWith("font-")}.joinToString(" ")
            node.children.forEach { build(it, used, if(node.type=="SelectionGroup")node else selection,inheritedStyle,visible&&node.shown&&(node.type!="Popup"||node.props.flag("value")),selected) }
            val physical = mutableListOf<Entry>()
            fun collect(child: Entry) {
                if (child.materialized) physical += child
                else {
                    (child.view.parent as? ViewGroup)?.removeView(child.view)
                    child.children.forEach(::collect)
                }
            }
            if (entry.materialized) node.children.mapNotNull { entries[it.id] }.forEach(::collect)
            val children = physical.map { it.view }
            for (index in group.childCount - 1 downTo 0) if (group.getChildAt(index) !in children)
                group.removeViewAt(index)
            children.forEachIndexed { index, child ->
                val childNode = physical[index].presentationNode
                val tokens = childNode.classes.split(classWhitespace)
                val flex = "flex-1" in tokens
                val fill = "fill" in tokens
                val lp =
                    when (group) {
                        is FlexViewGroup ->
                            FlexViewGroup.Params(LayoutStyle.parse(childNode.classes))
                        is ScrollView -> FrameLayout.LayoutParams(-1, -2)
                        is HorizontalScrollView -> FrameLayout.LayoutParams(-2, -1)
                        is EqualGrid, is SplitView -> ViewGroup.LayoutParams(-1,-2)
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
                    val previous = entry.node?.children?.getOrNull(index)
                    val unchanged = previous != null && previous.id == childNode.id && childNode.revision != 0L &&
                        previous.revision == childNode.revision
                    // setLayoutParams requests layout even for equal values.
                    // Preserve measurements of unchanged sibling branches.
                    if (!unchanged || !sameLayoutParams(child.layoutParams, lp)) child.layoutParams = lp
                }
            }
            if (group is FlexViewGroup) group.style = LayoutStyle.parse(node.classes).also {if(node.type=="SelectionGroup")it.horizontal=node.props.string("orientation","horizontal")=="horizontal"}
        }
        if(entry.native!=null&&(entry.node?.props!=node.props||entry.node?.decoded!=node.decoded))entry.native.update(node.decoded!!)
        val position = tableInfo[node.id]
        val table = tableSizes[node.id]
        val semantics = node.props.string("semantics")
        val control = node.type in setOf("Pressable", "Checkable")
        val hasSemantics = position != null || table != null || semantics == "heading" || control
        fun applySemantics(info: AccessibilityNodeInfo) {
            if (control) {
                info.className =
                    if (node.type == "Checkable" || node.props.string("role") == "radio")
                        "android.widget.CompoundButton"
                    else "android.widget.Button"
                info.isCheckable = node.type == "Checkable" || node.props.string("role") == "radio"
                info.isChecked = selected
                info.isSelected = selected
            }
            if (table != null) {
                info.collectionInfo = AccessibilityNodeInfo.CollectionInfo
                    .obtain(table.first, table.second, false)
            }
            if (position != null) {
                info.collectionItemInfo = AccessibilityNodeInfo.CollectionItemInfo
                    .obtain(position.first, 1, position.second, 1, position.third)
            }
            if (Build.VERSION.SDK_INT >= 28 && semantics in setOf("heading", "columnHeader", "rowHeader")) {
                info.isHeading = true
            }
        }
        if (view is RecyclerView) {
            // RecyclerView supplies collection metadata and accessible scroll actions.
            val delegate =
                if (hasSemantics)
                    object : RecyclerViewAccessibilityDelegate(view) {
                        override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfoCompat) {
                            super.onInitializeAccessibilityNodeInfo(host, info)
                            applySemantics(info.unwrap())
                        }
                    }
                else view.compatAccessibilityDelegate
            ViewCompat.setAccessibilityDelegate(view, delegate)
        } else if (hasSemantics) {
            view.accessibilityDelegate = object : View.AccessibilityDelegate() {
                override fun onInitializeAccessibilityNodeInfo(
                    host: View,
                    info: AccessibilityNodeInfo,
                ) {
                    super.onInitializeAccessibilityNodeInfo(host, info)
                    applySemantics(info)
                }
            }
        } else {
            view.accessibilityDelegate = null
        }
        entry.building=false
        motion(entry,node,visible,scopedTheme)
        updatePresentation(entry, node, context)
        entry.node = node; entry.renderContext = context
        return view
    }

    private fun updatePresentation(entry: Entry, node: RenderNode, context: RenderContext) {
        val view = entry.view
        val previous = entry.node
        val paintOnly = if (node.type in setOf("TextField", "TextArea", "Toggle", "Checkable", "Range", "Scrollbar")) setOf("value", "enabled", "selected") else setOf("enabled", "selected")
        val geometryChanged = previous == null || previous.type != node.type || previous.classes != node.classes ||
            previous.shown != node.shown || previous.props.filterKeys { it !in paintOnly } != node.props.filterKeys { it !in paintOnly } ||
            previous.theme != node.theme || previous.children.map { it.id } != node.children.map { it.id } || entry.renderContext != context
        val logicalChildren = node.children.mapNotNull { entries[it.id] }
        logicalChildren.forEach { it.parent = entry }
        entry.children = if (node.type in setOf("Popup", "List")) emptyList() else logicalChildren
        if (view is PopupHost) {
            val layout = portalLayouts.getOrPut(node.id) { PresentationLayout() }
            view.childrenHost.measureShared = { width, _ ->
                invalidateNativeGeometry()
                node.children.firstOrNull()?.id?.let { entries[it] }?.let { layout.measure(it, View.MeasureSpec.getSize(width), null) }
            }
            view.childrenHost.layoutShared = { layout.layout(); true }
        }
        if (geometryChanged) entry.invalidateGeometry()
    }

    private fun sameLayoutParams(current: ViewGroup.LayoutParams, next: ViewGroup.LayoutParams): Boolean {
        if (current.javaClass != next.javaClass || current.width != next.width || current.height != next.height)
            return false
        return when {
            current is FlexViewGroup.Params && next is FlexViewGroup.Params -> current.style == next.style
            current is FrameLayout.LayoutParams && next is FrameLayout.LayoutParams ->
                current.gravity == next.gravity && current.leftMargin == next.leftMargin &&
                    current.topMargin == next.topMargin && current.rightMargin == next.rightMargin &&
                    current.bottomMargin == next.bottomMargin && current.marginStart == next.marginStart &&
                    current.marginEnd == next.marginEnd
            else -> true
        }
    }

    private fun create(node: RenderNode): Entry {
        val context = root.context
        val factory = session.nativeAdapter(node.type) as? ViewFactory
        val eventOwner = Any()
        val incarnation = mounts.incarnation(node.id)
        val native = factory?.create(context) { name, payload ->
            if (shared[node.id]?.eventOwner === eventOwner && mounts.incarnation(node.id) == incarnation)
                emit(node.id, name, payload)
        }
        val view =
            native?.view
                ?: when (node.type) {
                    "Column", "SelectionGroup" -> FlexViewGroup(context, node.props.string("orientation")=="horizontal")
                    "Row" -> FlexViewGroup(context, true)
                    "View",
                    "Overlay",
                    "Pressable", "Checkable" -> StyledControlFrame(context)
                    "Theme", "Direction" -> StyledControlFrame(context)
                    "Gesture" -> GestureView(context)
                    "Grid" -> EqualGrid(context)
                    "Split" -> SplitView(context)
                    "Popup" -> PopupHost(context)
                    "Scrollbar" -> ScrollbarView(context)
                    "Range" -> RangeView(context)
                    "Meter" -> ProgressBar(context,null,android.R.attr.progressBarStyleHorizontal)
                    "RichText" -> TextView(context)
                    "Scroll" ->
                        if (node.props["axis"]?.jsonPrimitive?.content == "horizontal")
                            PagedHorizontalScrollView(context)
                        else FollowScrollView(context)
                    "Text" -> ReflowTextView(context)
                    "Button" -> StyledButton(context)
                    "Toggle" -> StyledSwitch(context)
                    "TextField",
                    "TextArea" -> InputBox(context, node.type == "TextArea")
                    "Progress" -> ProgressBar(context).apply { isIndeterminate = true }
                    "Divider" -> View(context)
                    "Image" -> RemoteImageView(context)
                    "Icon" -> if(node.props.containsKey("paths"))PathIconView(context)else TextView(context)
                    "List" ->
                        ViewportRecyclerView(context).apply {
                            layoutManager = LinearLayoutManager(context)
                            itemAnimator = null
                        }
                    else ->
                        throw ReloError("invalidArguments", "Missing View adapter: ${node.type}")
                }
        if(view.id==View.NO_ID)view.id=View.generateViewId()
        return Entry(view, native, factory, eventOwner).also {
            if (native != null) nativeEntries += it
            if (view is RecyclerView) {
                it.list = Rows(view, session, theme, images, shared,motionCoordinator,mounts)
                view.addOnScrollListener(object:RecyclerView.OnScrollListener(){override fun onScrolled(recyclerView:RecyclerView,dx:Int,dy:Int){motionCoordinator.refreshLoopViewports()}})
                view.itemAnimator=null
                view.adapter = it.list
            }
        }
    }

    private fun dispose(id: String) {
        val e = entries.remove(id) ?: return
        nativeEntries.remove(e)
        layoutEntries.remove(e)
        portalLayouts.remove(id)?.release()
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
        (e.view as? ReflowTextView)?.let {motionCoordinator.cancelTextTransition(it)}
        (e.view as? PopupHost)?.release()
        (e.view as? RemoteImageView)?.release()
        (e.view as? PagedHorizontalScrollView)?.release()
        e.list?.release()
        e.native?.release()
        e.motion?.release();e.motion=null
        if (e.view is InputBox) e.view.input.onCommitted = null
        (e.view.parent as? ViewGroup)?.removeView(e.view)
        if (shared[id] === e) shared.remove(id)
    }
    private fun makeExit(id:String){
        val entry=entries[id]?:return;val old=entry.motion?:return;val plan=old.plan?:return;val node=entry.node?:return;val view=entry.view
        if(ghosts.size>=32||!view.isShown||node.type=="Popup"||plan.exit.isEmpty()||session.motionPolicy!=MotionPolicy.System||view.width<=0||view.height<=0)return
        val bytes=view.width.toLong()*view.height*4
        if(bytes+ghosts.values.sumOf {it.second.allocationByteCount.toLong()}>16*1024*1024)return
        val bitmap=android.graphics.Bitmap.createBitmap(view.width,view.height,android.graphics.Bitmap.Config.ARGB_8888)
        view.draw(android.graphics.Canvas(bitmap))
        val image=ImageView(view.context);image.setImageBitmap(bitmap);image.setTag(R.id.relo_motion_appearance,view.getTag(R.id.relo_motion_appearance));image.isClickable=false;image.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        val xy=IntArray(2);val origin=IntArray(2);view.getLocationOnScreen(xy);root.getLocationOnScreen(origin);val transformedOrigin=FloatArray(2);view.matrix.mapPoints(transformedOrigin);val x=xy[0]-origin[0]-transformedOrigin[0].toInt();val y=xy[1]-origin[1]-transformedOrigin[1].toInt();image.layout(x,y,x+view.width,y+view.height)
        root.overlay.add(image)
        val next=MotionPresentation(image,motionCoordinator);old.handoff(next);next.ghost=true;next.update(node.copy(shown=false),plan,scopedTheme(view.context,node.theme),true)
        next.completed={next.release();root.overlay.remove(image);bitmap.recycle();ghosts.remove(id)}
        ghosts[id]=next to bitmap
        if(!next.running)next.completed?.invoke()
    }

    fun refreshImages() {
        motionCoordinator.paused=!images.started
        shared.values.forEach { (it.view as? RemoteImageView)?.setStarted(images.started);it.native?.setVisible(images.started&&it.view.isShown) }
        motionCoordinator.refreshLoopViewports()
    }

    private fun clearGhosts(){for((presentation,bitmap) in ghosts.values){presentation.release();root.overlay.remove(presentation.view);bitmap.recycle()};ghosts.clear()}
    fun release() {
        presentation.release()
        portalLayouts.values.forEach { it.release() }; portalLayouts.clear()
        entries.keys.toList().forEach(::dispose)
        for((presentation,bitmap) in ghosts.values){presentation.release();root.overlay.remove(presentation.view);bitmap.recycle()};ghosts.clear()
        root.removeAllViews()
        if(ownsMounts)mounts.release()
    }

    suspend fun command(id: String, name: String, payload: JsonElement): JsonElement {
        val entry = shared[id] ?: throw ReloError("missingRef", "Ref is not materialized")
        val view = entry.view
        if (!view.isShown || !view.isEnabled || entry.node?.shown==false || entry.renderContext?.visible==false)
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
                if (args.keys.any { it !in setOf("x", "y", "edge") })
                    throw ReloError("invalidArguments", "Unknown scroll argument")
                fun coordinate(n: String): Int {
                    val v = args[n]?.jsonPrimitive?.double ?: 0.0
                    if (!v.isFinite() || v < 0 || v > 1_000_000)
                        throw ReloError("invalidArguments", "Invalid scroll coordinate")
                    return view.dp(v.toFloat())
                }
                if(args["edge"]!=null){if(args.string("edge") !in setOf("start","end"))throw ReloError("invalidArguments","Unknown scroll edge");if(view is ScrollView)view.scrollTo(0,if(args.string("edge")=="end")maxOf(0,(view.getChildAt(0)?.height?:0)-view.height)else 0)else if(view is HorizontalScrollView)view.scrollTo(if(args.string("edge")=="end")maxOf(0,(view.getChildAt(0)?.width?:0)-view.width)else 0,0)}
                else if (view is PagedHorizontalScrollView && view.paging)
                    view.scrollToPageNear(coordinate("x"))
                else view.scrollTo(coordinate("x"), coordinate("y"))
            }
            else -> throw ReloError("missingRef", "Unsupported command")
        }
        return JsonObject(emptyMap())
    }
}

private data class RenderContext(
    val selectionID:String?,val selectionProps:JsonObject?,val inherited:String,val visible:Boolean,val selected:Boolean,
    val theme:RemoteTheme,val uiMode:Int,val fontScale:Float,val layoutDirection:Int,
    val imagesStarted:Boolean,val imageLoader:RemoteImageLoader,val tableRevision:Long,val motionPolicy:MotionPolicy,
)

private class Entry(
    val view: View,
    val native: NativeViewAdapter<Any>?,
    val factory: ViewFactory?,
    val eventOwner: Any = Any(),
) : PresentationWidget {
    var materialized = true
    override val presentationMaterialized get() = materialized
    override var presentationIdentity = ""
    override val presentationContentOrigin: Pair<Float, Float> get() =
        if (view is ScrollView || view is HorizontalScrollView) view.paddingLeft.toFloat() to view.paddingTop.toFloat() else 0f to 0f
    var parent: Entry? = null
    var children: List<Entry> = emptyList()
    var rootDirection = View.LAYOUT_DIRECTION_LTR
    private var geometryRevision = 0L
    fun invalidateGeometry() { geometryRevision++; parent?.invalidateGeometry() }
    override val presentationView get() = view
    override val presentationNode get() = checkNotNull(node)
    override val presentationChildren: List<PresentationWidget> get() = children
    override val presentationRevision get() = geometryRevision
    override val presentationRtl: Boolean get() = if (node?.type == "Direction") node?.props?.get("value")?.jsonPrimitive?.content == "rtl" else parent?.presentationRtl ?: (rootDirection == View.LAYOUT_DIRECTION_RTL)
    override val presentationNeedsTarget: Boolean get() = motion?.plan?.let { it.mask and 192 != 0 || it.enterTarget.width != null || it.enterTarget.height != null || it.exitTarget.width != null || it.exitTarget.height != null } == true
    override val presentationIntrinsicMetrics: com.relo_ui.internal.rust.LayoutMetrics? get() {
        // Protocol numbers may be encoded as 1.0 as well as 1.
        if (node?.type != "Text" || node?.props?.get("maxLines")?.jsonPrimitive?.doubleOrNull != 1.0 || view !is TextView || native != null) return null
        // Only unbreakable labels have equal min/max-content widths. Paragraphs,
        // CJK wrapping and rich text retain the native proposal callback.
        if (!view.text.all { it in '0'..'9' || it in 'a'..'z' || it in 'A'..'Z' }) return null
        view.measure(View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
        val density = view.resources.displayMetrics.density
        return com.relo_ui.internal.rust.LayoutMetrics(
            maxOf(0, view.measuredWidth - view.paddingLeft - view.paddingRight) / density,
            maxOf(0, view.measuredHeight - view.paddingTop - view.paddingBottom) / density,
            if (view.baseline >= 0) maxOf(0, view.baseline - view.paddingTop) / density else null,
        )
    }
    override fun presentationTarget(width: Float, height: Float) { motion?.measuredSize(width.toDouble(), height.toDouble()) }
    override val presentationOverrides: JsonObject? get() {
        val active = motion ?: return null
        if (active.measuringNatural || !active.layoutRunning) return null
        return buildJsonObject {
            active.width?.let { put("width", it) }; active.height?.let { put("height", it) }
            if (active.plan?.mask?.and(128) != 0) {
                val density = view.resources.displayMetrics.density
                put("padding", JsonArray(listOf(view.paddingTop, view.paddingRight, view.paddingBottom, view.paddingLeft).map { JsonPrimitive((it - view.layoutBorder) / density) }))
                (view as? FlexViewGroup)?.let { put("gapX", it.style.gapX); put("gapY", it.style.gapY) }
            }
            if (node?.shown == false) put("shown", true)
        }.takeUnless { it.isEmpty() }
    }
    override fun presentationStyleSource(paging: NativeLayoutPaging?): NativeLayoutSource {
        val current = presentationNode
        val density = view.resources.displayMetrics.density
        val padding = view.getTag(R.id.relo_target_padding) as? IntArray
            ?: intArrayOf(view.paddingLeft, view.paddingTop, view.paddingRight, view.paddingBottom)
        return NativeLayoutSource(
            classes = view.getTag(R.id.relo_resolved_classes) as? String ?: current.classes,
            propsJson = Json.encodeToString(JsonElement.serializer(), current.props),
            padding = listOf(padding[1], padding[2], padding[3], padding[0]).map { it / density },
            border = List(4) { view.layoutBorder / density },
            rtl = presentationRtl, shown = current.shown, stacked = parent?.node?.type == "Overlay",
            paging = paging, splitHandle = 44f, fillWidth = false, fillHeight = false,
            scrollChild = parent?.node?.type == "Scroll", minimumHeight = view.minimumHeight / density,
        )
    }
    var building=false
    var renderContext: RenderContext? = null
    var node: RenderNode? = null
    var selectionID: String? = null
    var motion:MotionPresentation?=null
    var list: Rows? = null
}

private class Rows(
    private val view: RecyclerView,
    private val session: RemoteSession,
    private val theme: () -> RemoteTheme,
    private val images: ImageEnvironment,
    private val shared: MutableMap<String, Entry>,
    private val motionCoordinator:MotionCoordinator,
    private val mounts:MountPlan,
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
                object:PresentationHostFrame(parent.context){override fun onLayout(changed:Boolean,l:Int,t:Int,r:Int,b:Int){super.onLayout(changed,l,t,r,b);(getChildAt(0)?.getTag(R.id.relo_motion_presentation) as? MotionPresentation)?.layoutCommitted()}}.apply {
                    layoutParams = RecyclerView.LayoutParams(-1, -2)
                }
            )
            .also { holders += it }

    override fun onBindViewHolder(holder: Holder, position: Int) {
        val node = nodes[position]
        if (holder.id != node.id) {
            holder.renderer?.release()
            holder.renderer = Renderer(holder.box, session, theme, images, shared,motionCoordinator,false,mounts,false)
            holder.id = node.id
        }
        holder.renderer!!.render(node)
        (holder.box as? PresentationHostFrame)?.let { host ->
            host.measureShared = { width, height -> holder.renderer?.measureShared(width, height) }
            host.layoutShared = { holder.renderer?.layoutShared() == true }
        }
    }

    override fun onViewRecycled(holder: Holder) {
        holder.renderer?.release()
        holder.renderer = null
        holder.id = null
    }

    fun update(nextNodes: List<RenderNode>) {
        val old = nodes
        if(old.map {it.id}!=nextNodes.map {it.id})holders.forEach {(it.box.getChildAt(0)?.getTag(R.id.relo_motion_presentation) as? MotionPresentation)?.prepareLayout(true)}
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
