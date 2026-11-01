package com.relo_ui.views

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import kotlin.math.max
import kotlin.math.min

/** GradientDrawable's stroke API rounds to whole pixels; motion needs fractional paint. */
internal class MotionShapeDrawable : GradientDrawable() {
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val strokeBounds = RectF()
    private var motionStroke = false

    fun presentStroke(width: Float, color: Int) {
        motionStroke = true
        super.setStroke(0, Color.TRANSPARENT)
        stroke.strokeWidth = max(0f, width)
        stroke.color = color
        invalidateSelf()
    }

    override fun draw(canvas: Canvas) {
        super.draw(canvas)
        if (!motionStroke || stroke.strokeWidth <= 0f) return
        val inset = min(stroke.strokeWidth, min(bounds.width(), bounds.height()).toFloat()) / 2
        strokeBounds.set(bounds)
        strokeBounds.inset(inset, inset)
        val radius = max(0f, min(cornerRadius, min(bounds.width(), bounds.height()) / 2f) - inset)
        val strokeAlpha = stroke.alpha
        stroke.alpha = strokeAlpha * alpha / 255
        canvas.drawRoundRect(strokeBounds, radius, radius, stroke)
        stroke.alpha = strokeAlpha
    }
}
