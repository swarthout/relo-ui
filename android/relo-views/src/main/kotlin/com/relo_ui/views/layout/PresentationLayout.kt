package com.relo_ui.views.layout

import android.graphics.Rect
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import com.relo_ui.core.ReloError
import com.relo_ui.core.RenderNode
import com.relo_ui.internal.rust.LayoutProbeMeasurer
import com.relo_ui.internal.rust.RustPresentation
import com.relo_ui.views.R
import java.lang.ref.WeakReference
import kotlin.math.roundToInt
import kotlinx.serialization.json.*

internal interface PresentationWidget {
    val presentationView: View
    val presentationNode: RenderNode
    val presentationChildren: List<PresentationWidget>
    val presentationRevision: Long
    val presentationRtl: Boolean
    val presentationNeedsTarget: Boolean
    val presentationOverrides: JsonObject?

    fun presentationTarget(width: Float, height: Float)

    fun presentationStyle(paging: JsonElement?): JsonObject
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
    companion object {
        val comparisonEnabled
            get() = System.getProperty("relo.shared.layout") == "1"
    }

    private data class Handle(val slot: UInt, val generation: UInt) {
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
    )

    private data class Paging(val pages: Int? = null, val page: Boolean = false)

    private val engine = RustPresentation(1u)
    private val cached = mutableMapOf<String, Cached>()
    private val handles = mutableMapOf<String, Handle>()
    private val widgets = mutableMapOf<Handle, WeakReference<PresentationWidget>>()
    private val frames = mutableMapOf<Handle, Rect>()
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

    fun measure(root: PresentationWidget, width: Int, height: Int?): Pair<Int, Int> {
        this.root = root
        val density = root.presentationView.resources.displayMetrics.density
        val candidates = mutableListOf<Pair<PresentationWidget, String>>()
        fun describe(
            widget: PresentationWidget,
            isRoot: Boolean = false,
            paging: Paging? = null,
        ): JsonElement {
            val node = widget.presentationNode
            val context =
                (if (isRoot) "$width:$height" else "") + "|$paging|${widget.presentationRtl}"
            val prior = cached[node.id]
            if (
                prior?.widget?.get() === widget &&
                    prior.revision == widget.presentationRevision &&
                    prior.context == context
            )
                return buildJsonObject { put("reuse", prior.handle.json()) }
            var childPaging: Paging? = null
            val role =
                if (paging?.page == true) buildJsonObject { put("page", paging.pages) }
                else if (paging != null) {
                    if (node.type == "Row") {
                        val count = maxOf(1, widget.presentationChildren.size)
                        childPaging = Paging(count, true)
                        buildJsonObject { put("strip", count) }
                    } else {
                        childPaging = paging
                        JsonPrimitive("wrapper")
                    }
                } else null
            if (
                node.type == "Scroll" &&
                    node.props["axis"]?.jsonPrimitive?.content == "horizontal" &&
                    node.props["pageExtent"]?.jsonPrimitive?.content == "viewport"
            )
                childPaging = Paging()
            val style = widget.presentationStyle(role).toMutableMap()
            if (isRoot) {
                if (style["width"] == JsonPrimitive("auto"))
                    style["width"] = buildJsonObject { put("percent", 1) }
                if (height != null && style["height"] == JsonPrimitive("auto"))
                    style["height"] = buildJsonObject { put("percent", 1) }
            }
            val children = widget.presentationChildren.map { describe(it, paging = childPaging) }
            candidates += widget to context
            return buildJsonObject {
                put("key", node.id)
                put("kind", node.type)
                put("layout", JsonObject(style))
                put("properties", JsonObject(emptyMap()))
                put(
                    "intrinsicRevision",
                    if (children.isEmpty()) JsonPrimitive(widget.presentationRevision) else JsonNull,
                )
                put("children", JsonArray(children))
            }
        }
        val prepared =
            Json.parseToJsonElement(engine.prepare(describe(root, true).toString(), false))
                .jsonObject
        val batch =
            Json.parseToJsonElement(
                    engine.commit(prepared.getValue("token").jsonPrimitive.long.toUInt())
                )
                .jsonObject
        for (item in batch.getValue("operations").jsonArray) {
            val operation = item.jsonObject
            val node = operation["node"]?.let(::handle) ?: continue
            when (operation.getValue("op").jsonPrimitive.content) {
                "create" -> handles[operation.getValue("key").jsonPrimitive.content] = node
                "retire" -> {
                    widgets.remove(node)?.get()?.let { widget ->
                        if (handles[widget.presentationNode.id] == node) {
                            handles.remove(widget.presentationNode.id)
                            cached.remove(widget.presentationNode.id)
                        }
                        widget.presentationView.setTag(R.id.relo_shared_frame, null)
                    }
                    frames.remove(node)
                    targets.remove(node)
                    targetWidgets.remove(node)
                }
            }
        }
        for ((widget, context) in candidates) {
            val handle = handles.getValue(widget.presentationNode.id)
            val reference = WeakReference(widget)
            cached[widget.presentationNode.id] =
                Cached(reference, widget.presentationRevision, context, handle)
            widgets[handle] = reference
            if (widget.presentationNeedsTarget) targetWidgets += handle else targetWidgets -= handle
        }
        val measured = mutableSetOf<View>()
        val measurer =
            object : LayoutProbeMeasurer {
                override fun measure(request: String): String {
                    val input = Json.parseToJsonElement(request).jsonObject
                    val widget =
                        widgets[handles[input.getValue("node").jsonPrimitive.content]]?.get()
                            ?: throw ReloError("layoutError", "Retired measurement target")
                    val view = widget.presentationView
                    measured += view
                    val known = input["knownWidth"]?.jsonPrimitive?.floatOrNull
                    val limit =
                        (input["availableWidth"] as? JsonObject)
                            ?.get("definite")
                            ?.jsonPrimitive
                            ?.float
                    val horizontal = view.paddingLeft + view.paddingRight
                    val vertical = view.paddingTop + view.paddingBottom
                    val minimum =
                        if (
                            known == null &&
                                input["availableWidth"] == JsonPrimitive("minContent") &&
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
                    return buildJsonObject {
                            put("width", maxOf(0, view.measuredWidth - horizontal) / density)
                            put("height", maxOf(0, view.measuredHeight - vertical) / density)
                            put(
                                "firstBaseline",
                                if (view is TextView && view.baseline >= 0)
                                    JsonPrimitive(
                                        maxOf(0, view.baseline - view.paddingTop) / density
                                    )
                                else JsonNull,
                            )
                        }
                        .toString()
                }
            }
        if (targetWidgets.isNotEmpty()) {
            val result =
                Json.parseToJsonElement(
                        engine.computeTargets(width / density, height?.div(density), measurer)
                    )
                    .jsonObject
            for (item in result.getValue("frames").jsonArray) {
                val positioned = item.jsonObject
                val node = handle(positioned.getValue("node"))
                val frame = positioned.getValue("frame").jsonObject
                targets[node] =
                    frame.getValue("width").jsonPrimitive.float to
                        frame.getValue("height").jsonPrimitive.float
            }
            for (node in targetWidgets) targets[node]?.let { size ->
                widgets[node]?.get()?.presentationTarget(size.first, size.second)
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
        val result =
            Json.parseToJsonElement(engine.compute(width / density, height?.div(density), measurer))
                .jsonObject
        for (item in result.getValue("frames").jsonArray) {
            val positioned = item.jsonObject
            val node = handle(positioned.getValue("node"))
            val frame = positioned.getValue("frame").jsonObject
            val x = frame.getValue("x").jsonPrimitive.float * density
            val y = frame.getValue("y").jsonPrimitive.float * density
            val rect =
                Rect(
                    x.roundToInt(),
                    y.roundToInt(),
                    (x + frame.getValue("width").jsonPrimitive.float * density).roundToInt(),
                    (y + frame.getValue("height").jsonPrimitive.float * density).roundToInt(),
                )
            frames[node] = rect
            widgets[node]?.get()?.presentationView?.let { view ->
                view.setTag(R.id.relo_shared_frame, rect)
                measured += view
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
        root.presentationView.measure(
            View.MeasureSpec.makeMeasureSpec(rect.width(), View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(rect.height(), View.MeasureSpec.EXACTLY),
        )
        return rect.width() to rect.height()
    }

    fun layout() {
        fun apply(widget: PresentationWidget) {
            val view = widget.presentationView
            SharedFrames.frame(view)?.let { view.layout(it.left, it.top, it.right, it.bottom) }
            widget.presentationChildren.forEach(::apply)
        }
        root?.let(::apply)
    }

    fun release() {
        widgets.values.forEach { it.get()?.presentationView?.setTag(R.id.relo_shared_frame, null) }
        widgets.clear()
        cached.clear()
        handles.clear()
        frames.clear()
        targets.clear()
        targetWidgets.clear()
        root = null
        engine.destroy()
    }
}
