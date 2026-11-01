package com.relo_ui.views

import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.Paint
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.Switch
import android.widget.TextView
import com.relo_ui.core.RenderNode
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

/** Resolved state styles refresh in drawableStateChanged without rebuilding a session. */
internal interface StatefulStyle {
    var refreshStyle: (() -> Unit)?
}

internal class StyledControlFrame(context: android.content.Context) : android.widget.FrameLayout(context), StatefulStyle {
    override var refreshStyle: (() -> Unit)? = null
    override fun onMeasure(width: Int, height: Int) {
        com.relo_ui.views.layout.SharedFrames.measureChildren(this)?.let { setMeasuredDimension(it.width(), it.height()); return }
        super.onMeasure(width, height)
    }
    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        if (!com.relo_ui.views.layout.SharedFrames.layoutChildren(this)) super.onLayout(changed, left, top, right, bottom)
    }
    override fun drawableStateChanged() { super.drawableStateChanged(); refreshStyle?.invoke() }
}

// Framework widget: the renderer also supports hosts without an AppCompat theme.
@android.annotation.SuppressLint("AppCompatCustomView")
internal class StyledButton(context: android.content.Context) : Button(context), StatefulStyle {
    override var refreshStyle: (() -> Unit)? = null

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        refreshStyle?.invoke()
    }
}

internal class StyledSwitch(context: android.content.Context) : Switch(context), StatefulStyle {
    override var refreshStyle: (() -> Unit)? = null

    override fun drawableStateChanged() {
        super.drawableStateChanged()
        refreshStyle?.invoke()
    }
}

internal fun applyStyle(view: View, node: RenderNode, theme: RemoteTheme, onStyled: (() -> Unit)? = null) {
    if (view is StatefulStyle) {
        var refreshing = false
        view.refreshStyle = {
            if (!refreshing) {
                refreshing = true
                try {
                    renderStyle(view, node, theme)
                    onStyled?.invoke()
                } finally {
                    refreshing = false
                }
            }
        }
        view.refreshStyle?.invoke()
    } else { renderStyle(view, node, theme); onStyled?.invoke() }
}

internal val classWhitespace = Regex("\\s+")
private val spacing = Regex("p[xytsbelr]?-(?:0|[1-9][0-9]{0,2})(?:\\.5)?")
private val fontSizes =
    mapOf(
        "large-title" to 34f,
        "title" to 28f,
        "headline" to 18f,
        "body" to 15f,
        "callout" to 14f,
        "caption" to 12f,
        "button" to 14f,
    )
private val radii =
    mapOf(
        "none" to 0f,
        "sm" to 4f,
        "md" to 6f,
        "lg" to 8f,
        "xl" to 12f,
        "2xl" to 16f,
        "card" to 12f,
        "control" to 8f,
        "full" to 999f,
    )

internal data class MotionAppearance(val shape:GradientDrawable?,val background:Int,val border:Int,val foreground:Int,val radius:Float,val borderWidth:Float,val elevation:Float)
private fun renderStyle(view: View, node: RenderNode, theme: RemoteTheme) {
    fun color(name: String) = theme.color(view.context, name)
    val bits=(if(view.isSelected)1 else 0) or (if(node.props["expanded"]==JsonPrimitive(true))2 else 0) or (if(view.isPressed)4 else 0) or (if(view.hasFocus())8 else 0) or (if((node.props["validationMessage"] as? JsonPrimitive)?.content?.isNotEmpty()==true)16 else 0) or (if(!view.isEnabled)32 else 0)
    val reduced=node.theme.motion!=com.relo_ui.core.MotionPolicy.System||android.provider.Settings.Global.getFloat(view.context.contentResolver,android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,1f)<=0
    val tokens = com.relo_ui.core.MotionPlan.compile(node.classes,bits,reduced).style.split(classWhitespace).filter { it.isNotBlank() }
    val active = tokens.filter { ':' !in it }.toMutableList()
    // Lowest to highest priority. A state only overrides properties it declares.
    val invalid =
        (node.props["validationMessage"]?.takeUnless { it == JsonNull } as? JsonPrimitive)
            ?.content
            ?.isNotEmpty() == true
    val states =
        listOf(
            "selected" to view.isSelected,
            "expanded" to (node.props["expanded"] == JsonPrimitive(true)),
            "pressed" to view.isPressed,
            "focused" to view.hasFocus(),
            "invalid" to invalid,
            "disabled" to !view.isEnabled,
        )
    states
        .filter { it.second }
        .forEach { (state, _) ->
            active += tokens.filter { it.startsWith("$state:") }.map { it.substringAfter(':') }
        }
    view.setTag(R.id.relo_resolved_classes, active.joinToString(" "))
    val button = view is Button && node.type == "Button"
    val input = view is EditText
    var foreground = color("foreground")
    var background = Color.TRANSPARENT
    var border = color("border")
    var borderWidth = 0f
    var radius = 0f
    var font = "body"
    var weight = Typeface.NORMAL
    var alignment = if (button) Gravity.CENTER else Gravity.START or Gravity.CENTER_VERTICAL
    val padding = IntArray(4)
    var elevation = 0f
    if (button) {
        font = "button"
        weight = Typeface.BOLD
        radius = 8f
        padding[0] = view.dp(16f)
        padding[2] = view.dp(16f)
        padding[1] = view.dp(10f)
        padding[3] = view.dp(10f)
        if ("button-prominent" in active) {
            background = color("accent")
            foreground = color("on-accent")
        }
        if ("button-bordered" in active) {
            background = color("card")
            borderWidth = 1f
        }
    }
    if (input) {
        background = color("card")
        borderWidth = 1f
        radius = 8f
        padding[0] = view.dp(12f)
        padding[2] = view.dp(12f)
        padding[1] = view.dp(12f)
        padding[3] = view.dp(12f)
        if ("input-filled" in active) background = color("muted")
        if (view.hasFocus()) {
            border = color("ring")
            borderWidth = 2f
        }
        if (invalid) border = color("danger")
    }
    val rtl = view.layoutDirection == View.LAYOUT_DIRECTION_RTL
    for (token in active) {
        val name = token.substringAfter('-')
        when {
            token == "text-left" -> alignment = Gravity.LEFT or Gravity.CENTER_VERTICAL
            token == "text-right" -> alignment = Gravity.RIGHT or Gravity.CENTER_VERTICAL
            token == "text-center" -> alignment = Gravity.CENTER
            token.startsWith("text-") -> foreground = color(name)
            token.startsWith("bg-") -> background = color(name)
            token in setOf("border", "border-0", "border-2") ->
                borderWidth =
                    when (token) {
                        "border-0" -> 0f
                        "border-2" -> 2f
                        else -> 1f
                    }
            token.startsWith("border-") -> {
                border = color(name)
                borderWidth = maxOf(borderWidth, 1f)
            }
            token == "font-normal" -> weight = Typeface.NORMAL
            token in setOf("font-medium", "font-semibold", "font-bold") -> weight = Typeface.BOLD
            token.startsWith("font-") -> {
                font = name
                weight =
                    if (font in setOf("large-title", "title", "headline", "button")) Typeface.BOLD
                    else Typeface.NORMAL
            }
            token.startsWith("rounded-") -> radius = theme.radii[name] ?: radii[name] ?: 0f
            token == "shadow-sm" -> elevation = 1f
            token == "shadow-none" -> elevation = 0f
            token.matches(spacing) -> {
                val amount = view.dp(name.toFloat() * 4)
                val edges =
                    when (token.substringBefore('-')) {
                        "p" -> listOf(0, 1, 2, 3)
                        "px" -> listOf(0, 2)
                        "py" -> listOf(1, 3)
                        "pt" -> listOf(1)
                        "pb" -> listOf(3)
                        "ps" -> listOf(if (rtl) 2 else 0)
                        "pe" -> listOf(if (rtl) 0 else 2)
                        "pl" -> listOf(0)
                        else -> listOf(2)
                    }
                edges.forEach { padding[it] = amount }
            }
        }
    }
    if (!view.isEnabled) {
        if (tokens.none { it.startsWith("disabled:text-") }) foreground = color("disabled")
        if (button && tokens.none { it.startsWith("disabled:bg-") })
            background = color("surface-disabled")
    }
    if (view is TextView) {
        view.textSize = theme.fontSizes[font] ?: fontSizes[font] ?: 14f
        view.setTypeface(Typeface.create("sans-serif", weight))
        view.setTextColor(foreground)
        view.gravity = alignment
        view.includeFontPadding = false
        view.paintFlags = if ("line-through" in active) view.paintFlags or Paint.STRIKE_THRU_TEXT_FLAG else view.paintFlags and Paint.STRIKE_THRU_TEXT_FLAG.inv()
        view.paintFlags = if ("underline" in active) view.paintFlags or Paint.UNDERLINE_TEXT_FLAG else view.paintFlags and Paint.UNDERLINE_TEXT_FLAG.inv()
        if (!button && !input) view.setLineSpacing(view.dp(3f).toFloat(), 1f)
        if (input) view.setHintTextColor(color("muted-foreground"))
    }
    if (view is Switch) {
        view.thumbTintList =
            ColorStateList(
                arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
                intArrayOf(color("accent"), color("muted-foreground")),
            )
        view.trackTintList = ColorStateList.valueOf(color("border"))
        view.switchPadding = view.dp(12f)
    }
    // InputBox owns its label; only the editor receives the input chrome.
    var motionShape:GradientDrawable?=null
    if (node.type !in setOf("TextField", "TextArea") || input || view is TextView) {
        val shape =
            MotionShapeDrawable().apply {
                setColor(background)
                cornerRadius = view.dp(radius).toFloat()
                if (borderWidth > 0) setStroke(view.dp(borderWidth), border)
            }
        motionShape=shape
        view.backgroundTintList = null
        view.background =
            if (button || node.type == "Pressable")
                RippleDrawable(
                    ColorStateList.valueOf(color("foreground") and 0x00ffffff or 0x18000000),
                    shape,
                    null,
                )
            else shape
        view.elevation = view.dp(elevation).toFloat()
        view.clipToOutline = radius > 0
        // Native control chrome stays part of its intrinsic metrics. Authored
        // borders on boxes participate in CSS border-box layout.
        var authoredBorder = 0f
        for (token in active) when {
            token == "border" -> authoredBorder = 1f
            token == "border-0" -> authoredBorder = 0f
            token == "border-2" -> authoredBorder = 2f
            token == "border-4" -> authoredBorder = 4f
            token.startsWith("border-") -> authoredBorder = maxOf(authoredBorder, 1f)
        }
        view.setTag(R.id.relo_layout_border, view.dp(authoredBorder))
        view.setTag(R.id.relo_target_padding, padding.copyOf())
        view.setContentPadding(padding[0], padding[1], padding[2], padding[3])
    }
    if (button) {
        view.minimumWidth = view.dp(48f)
        view.minimumHeight = view.dp(48f)
        view.stateListAnimator = null
    }
    view.alpha = (active.lastOrNull {it.startsWith("opacity-")}?.substringAfter('-')?.toFloatOrNull()?.div(100)) ?: 1f
    if (view is PathIconView) { view.color=foreground;view.invalidate() }
    if (view is android.view.ViewGroup) {
        val viewport = view is android.widget.ScrollView ||
            view is android.widget.HorizontalScrollView || view is androidx.recyclerview.widget.RecyclerView
        view.clipChildren = viewport || "overflow-hidden" in active
    }
    view.tag = node.id
    view.setTag(R.id.relo_motion_appearance,MotionAppearance(motionShape,background,border,foreground,radius,borderWidth,elevation))
}

/** Authored border space is separate from animated CSS padding. */
internal val View.layoutBorder: Int get() = getTag(R.id.relo_layout_border) as? Int ?: 0
internal fun View.setContentPadding(left: Int, top: Int, right: Int, bottom: Int) {
    val border = layoutBorder
    setPadding(left + border, top + border, right + border, bottom + border)
}
