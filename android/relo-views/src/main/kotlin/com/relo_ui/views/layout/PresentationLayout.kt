package com.relo_ui.views.layout

import android.graphics.Rect
import android.os.Trace
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import com.relo_ui.core.ReloError
import com.relo_ui.core.RenderNode
import com.relo_ui.internal.rust.LayoutMeasurer
import com.relo_ui.internal.rust.LayoutMeasureRequest
import com.relo_ui.internal.rust.LayoutMetrics
import com.relo_ui.internal.rust.LayoutSpace
import com.relo_ui.internal.rust.RustPresentation
import com.relo_ui.internal.rust.NativeLayoutHandle
import com.relo_ui.internal.rust.NativeLayoutInput
import com.relo_ui.internal.rust.NativeLayoutPaging
import com.relo_ui.internal.rust.NativeLayoutSource
import com.relo_ui.views.R
import com.relo_ui.views.preservesExitGeometry
import java.lang.ref.WeakReference
import kotlin.math.roundToInt
import kotlinx.serialization.json.*

private inline fun <T> traceLayout(name: String, block: () -> T): T {
    Trace.beginSection(name)
    return try { block() } finally { Trace.endSection() }
}

internal interface PresentationWidget {
    val presentationView: View
    val presentationNode: RenderNode
    val presentationChildren: List<PresentationWidget>
    val presentationMaterialized: Boolean
    val presentationIdentity: String
    /** Native scroll content starts after its physical padding, in pixels. */
    val presentationContentOrigin: Pair<Float, Float>
    val presentationRevision: Long
    val presentationRtl: Boolean
    val presentationNeedsTarget: Boolean
    val presentationIntrinsicMetrics: LayoutMetrics?
    val presentationOverrides: JsonObject?

    fun presentationTarget(width: Float, height: Float)

    fun presentationStyleSource(paging: NativeLayoutPaging?): NativeLayoutSource
}

/** Native container plumbing only. Geometry is already resolved by Rust. */
internal object SharedFrames {
    fun frame(view: View) = view.getTag(R.id.relo_shared_frame) as? Rect

    fun measureChildren(group: ViewGroup): Rect? {
        val own = frame(group) ?: return null
        for (index in 0 until group.childCount) {
            val child = group.getChildAt(index)
            val rect = frame(child) ?: continue
            child.measure(
                View.MeasureSpec.makeMeasureSpec(rect.width(), View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(rect.height(), View.MeasureSpec.EXACTLY),
            )
        }
        return own
    }

    fun layoutChildren(group: ViewGroup): Boolean {
        if (frame(group) == null) return false
        for (index in 0 until group.childCount) {
            val child = group.getChildAt(index)
            val rect = frame(child) ?: continue
            child.layout(rect.left, rect.top, rect.right, rect.bottom)
        }
        return true
    }
}

/** One retained layout owner per native surface or virtualized/portal root. */
internal class PresentationLayout {
    private data class Handle(val slot: UInt, val generation: UInt) {
        fun native() = NativeLayoutHandle(slot, generation)
        fun json() = buildJsonObject {
            put("slot", slot.toLong())
            put("generation", generation.toLong())
        }
    }

    private data class Cached(
        val widget: WeakReference<PresentationWidget>,
        val revision: Long,
        val context: String,
        val handle: Handle,
        val key: String,
    )

    private data class Paging(val pages: Int? = null, val page: Boolean = false)

    private val engine = RustPresentation(1u)
    private val cached = mutableMapOf<String, Cached>()
    private val handles = mutableMapOf<String, Handle>()
    private val logicalIDs = mutableMapOf<Handle, String>()
    private val widgets = mutableMapOf<Handle, WeakReference<PresentationWidget>>()
    private val frames = mutableMapOf<Handle, Rect>()
    private val nativeFrames = mutableMapOf<Handle, JsonObject>()
    private val pendingLayout = linkedSetOf<View>()
    private val targets = mutableMapOf<Handle, Pair<Float, Float>>()
    private val targetWidgets = mutableSetOf<Handle>()
    private var root: PresentationWidget? = null

    private fun handle(value: JsonElement): Handle {
        val input = value.jsonObject
        return Handle(
            input.getValue("slot").jsonPrimitive.long.toUInt(),
            input.getValue("generation").jsonPrimitive.long.toUInt(),
        )
    }

    private fun measurementHandle(address: String): Handle {
        val parts = address.split(':', limit = 2)
        val slot = parts.getOrNull(0)?.toUIntOrNull()
        val generation = parts.getOrNull(1)?.toUIntOrNull()
        if (slot == null || generation == null) throw ReloError("layoutError", "Invalid measurement target")
        return Handle(slot, generation)
    }

    fun measure(root: PresentationWidget, width: Int, height: Int?): Pair<Int, Int> {
        this.root = root
        val density = root.presentationView.resources.displayMetrics.density
        val candidates = mutableListOf<Triple<PresentationWidget, String, String>>()
        val aliases = mutableMapOf<String, String>()
        val measured = mutableSetOf<View>()
        fun describe(
            widget: PresentationWidget,
            isRoot: Boolean = false,
            paging: Paging? = null,
            parentKey: String = "",
        ): NativeLayoutInput {
            val node = widget.presentationNode
            val key = if (parentKey.isEmpty()) widget.presentationIdentity else "$parentKey/${widget.presentationIdentity}"
            val context =
                (if (isRoot) "$width:$height" else "") + "|$paging|${widget.presentationRtl}"
            val prior = cached[node.id]
            if (
                prior?.widget?.get() === widget &&
                    prior.revision == widget.presentationRevision &&
                    prior.context == context && prior.key == key
            )
                return NativeLayoutInput.Reuse(prior.handle.native())
            var childPaging: Paging? = null
            val role =
                if (paging?.page == true) NativeLayoutPaging.Page(paging.pages!!.toUShort())
                else if (paging != null) {
                    if (node.type == "Row") {
                        val count = maxOf(1, widget.presentationChildren.size)
                        childPaging = Paging(count, true)
                        NativeLayoutPaging.Strip(count.toUShort())
                    } else {
                        childPaging = paging
                        NativeLayoutPaging.Wrapper
                    }
                } else null
            if (
                node.type == "Scroll" &&
                    node.props["axis"]?.jsonPrimitive?.content == "horizontal" &&
                    node.props["pageExtent"]?.jsonPrimitive?.content == "viewport"
            )
                childPaging = Paging()
            val source = widget.presentationStyleSource(role).copy(
                fillWidth = isRoot, fillHeight = isRoot && height != null,
            )
            val children = widget.presentationChildren.map { describe(it, paging = childPaging, parentKey = key) }
            val metrics = widget.presentationIntrinsicMetrics
            if (metrics != null) measured += widget.presentationView
            candidates += Triple(widget, context, key)
            aliases[key] = node.id
            return NativeLayoutInput.Node(
                key = key, kind = node.type, source = source,
                materialized = widget.presentationMaterialized,
                intrinsicRevision = if (children.isEmpty()) widget.presentationRevision.toULong() else null,
                intrinsicMetrics = metrics, children = children,
            )
        }
        val description = traceLayout("ReloLayout.describe") { describe(root, true) }
        val token = traceLayout("ReloLayout.prepare") {
            engine.prepareNative(description, false)
        }
        val batch = traceLayout("ReloLayout.commit") {
            Json.parseToJsonElement(
                    engine.commit(token)
                )
                .jsonObject
        }
        for (item in batch.getValue("operations").jsonArray) {
            val operation = item.jsonObject
            val node = operation["node"]?.let(::handle) ?: continue
            when (operation.getValue("op").jsonPrimitive.content) {
                "create" -> {
                    val id = aliases.getValue(operation.getValue("key").jsonPrimitive.content)
                    handles[id] = node; logicalIDs[node] = id
                }
                "retire" -> {
                    logicalIDs.remove(node)?.let { id ->
                        if (handles[id] == node) { handles.remove(id); cached.remove(id) }
                    }
                    widgets.remove(node)?.get()?.let { widget ->
                        widget.presentationView.setTag(R.id.relo_shared_frame, null)
                        pendingLayout.remove(widget.presentationView)
                    }
                    frames.remove(node)
                    nativeFrames.remove(node)
                    targets.remove(node)
                    targetWidgets.remove(node)
                }
            }
        }
        for ((widget, context, key) in candidates) {
            val handle = handles.getValue(widget.presentationNode.id)
            val reference = WeakReference(widget)
            cached[widget.presentationNode.id] =
                Cached(reference, widget.presentationRevision, context, handle, key)
            widgets[handle] = reference
            if (widget.presentationNeedsTarget) targetWidgets += handle else targetWidgets -= handle
        }
        val measurer =
            object : LayoutMeasurer {
                override fun measure(request: LayoutMeasureRequest): LayoutMetrics = traceLayout("ReloLayout.nativeMeasure") {
                    val widget =
                        widgets[measurementHandle(request.node)]?.get()
                            ?: throw ReloError("layoutError", "Retired measurement target")
                    val view = widget.presentationView
                    measured += view
                    val known = request.knownWidth
                    val limit = (request.availableWidth as? LayoutSpace.Definite)?.value
                    val horizontal = view.paddingLeft + view.paddingRight
                    val vertical = view.paddingTop + view.paddingBottom
                    val minimum =
                        if (
                            known == null &&
                                request.availableWidth is LayoutSpace.MinContent &&
                                view is TextView
                        ) {
                            val breaks =
                                android.icu.text.BreakIterator.getLineInstance(
                                    view.resources.configuration.locales[0]
                                )
                            val text = view.text
                            breaks.setText(text.toString())
                            var start = breaks.first()
                            var end = breaks.next()
                            var widest = 0f
                            while (end != android.icu.text.BreakIterator.DONE) {
                                var trimmed = end
                                while (
                                    trimmed > start && text[trimmed - 1].isWhitespace()
                                ) trimmed--
                                widest =
                                    maxOf(
                                        widest,
                                        android.text.Layout.getDesiredWidth(
                                            text,
                                            start,
                                            trimmed,
                                            view.paint,
                                        ),
                                    )
                                start = end
                                end = breaks.next()
                            }
                            maxOf(widest, (view.minimumWidth - horizontal).toFloat()) / density
                        } else null
                    val contentWidth = known ?: minimum ?: limit
                    val mode =
                        if (known != null) View.MeasureSpec.EXACTLY
                        else if (contentWidth != null) View.MeasureSpec.AT_MOST
                        else View.MeasureSpec.UNSPECIFIED
                    val proposedWidth =
                        contentWidth?.let { (it * density).roundToInt() + horizontal } ?: 0
                    view.measure(
                        View.MeasureSpec.makeMeasureSpec(proposedWidth, mode),
                        View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
                    )
                    LayoutMetrics(
                        width = maxOf(0, view.measuredWidth - horizontal) / density,
                        height = maxOf(0, view.measuredHeight - vertical) / density,
                        firstBaseline = if (view is TextView && view.baseline >= 0)
                            maxOf(0, view.baseline - view.paddingTop) / density else null,
                    )
                }
            }
        if (targetWidgets.isNotEmpty()) {
            val result = traceLayout("ReloLayout.targets") {
                engine.computeTargetSizes(width / density, height?.div(density),
                    targetWidgets.map { it.native() }, measurer)
            }
            for (target in result) {
                val node = Handle(target.node.slot, target.node.generation)
                targets[node] = target.width to target.height
            }
            for (node in targetWidgets) targets[node]?.let { size ->
                widgets[node]?.get()?.takeUnless { it.presentationView.preservesExitGeometry() }?.presentationTarget(size.first, size.second)
            }
        }
        val overrides =
            targetWidgets.mapNotNull { node ->
                widgets[node]?.get()?.presentationOverrides?.let { values ->
                    buildJsonObject {
                        put("node", node.json())
                        put("values", values)
                    }
                }
            }
        engine.setLayoutOverrides(JsonArray(overrides).toString())
        val result = traceLayout("ReloLayout.compute") {
            Json.parseToJsonElement(engine.compute(width / density, height?.div(density), measurer))
                .jsonObject
        }
        for (item in result.getValue("frames").jsonArray) {
            val positioned = item.jsonObject
            val node = handle(positioned.getValue("node"))
            val native = positioned["native"] as? JsonObject
            if (native == null) {
                nativeFrames.remove(node)
                widgets[node]?.get()?.presentationView?.setTag(R.id.relo_shared_frame, null)
                continue
            }
            nativeFrames[node] = native
        }
        // Round absolute edges once, then express them in the physical parent.
        // This avoids accumulating pixel errors through flattened ancestors.
        for (item in result.getValue("frames").jsonArray) {
            val node = handle(item.jsonObject.getValue("node"))
            if (widgets[node]?.get()?.presentationView?.preservesExitGeometry() == true) continue
            val native = nativeFrames[node] ?: continue
            val frame = native.getValue("frame").jsonObject
            val parent = native["parent"]?.takeUnless { it == JsonNull }?.let(::handle)
            val origin = parent?.let { widgets[it]?.get()?.presentationContentOrigin } ?: (0f to 0f)
            fun number(name: String) = native.getValue(name).jsonPrimitive.float * density
            val x = number("absoluteX")
            val y = number("absoluteY")
            val parentX = (number("parentAbsoluteX") + origin.first).roundToInt()
            val parentY = (number("parentAbsoluteY") + origin.second).roundToInt()
            val rect = Rect(
                x.roundToInt() - parentX,
                y.roundToInt() - parentY,
                (x + frame.getValue("width").jsonPrimitive.float * density).roundToInt() - parentX,
                (y + frame.getValue("height").jsonPrimitive.float * density).roundToInt() - parentY,
            )
            frames[node] = rect
            widgets[node]?.get()?.presentationView?.let { view ->
                view.setTag(R.id.relo_shared_frame, rect)
                measured += view
                pendingLayout += view
            }
        }
        for (view in measured) {
            var at: View? = view
            while (at != null) {
                at.forceLayout()
                if (at === root.presentationView) break
                at = at.parent as? View
            }
        }
        val rect = frames.getValue(handles.getValue(root.presentationNode.id))
        traceLayout("ReloLayout.nativeTree") { root.presentationView.measure(
            View.MeasureSpec.makeMeasureSpec(rect.width(), View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(rect.height(), View.MeasureSpec.EXACTLY),
        )
        }
        return rect.width() to rect.height()
    }

    fun layout() {
        // Native containers lay out their actual children. Custom containers may
        // not use SharedFrames, so also apply the changed descendants directly.
        root?.presentationView?.let { view ->
            SharedFrames.frame(view)?.let { view.layout(it.left, it.top, it.right, it.bottom) }
        }
        for (view in pendingLayout) {
            SharedFrames.frame(view)?.let { view.layout(it.left, it.top, it.right, it.bottom) }
        }
        pendingLayout.clear()
    }

    fun release() {
        widgets.values.forEach { it.get()?.presentationView?.setTag(R.id.relo_shared_frame, null) }
        widgets.clear()
        cached.clear()
        handles.clear()
        logicalIDs.clear()
        frames.clear()
        nativeFrames.clear()
        pendingLayout.clear()
        targets.clear()
        targetWidgets.clear()
        root = null
        engine.destroy()
    }
}
