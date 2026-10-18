package com.relo_ui.views.layout

import android.content.Context
import android.view.ViewGroup
import com.relo_ui.core.layout.LayoutStyle

/** Physical container only. The retained Rust tree owns sizing and placement. */
internal class FlexViewGroup(context: Context, private val row: Boolean) : ViewGroup(context) {
    var style = LayoutStyle()
        set(value) { if (field != value) { field = value; requestLayout() } }
    var pageWidth: Int? = null
    class Params(val style: LayoutStyle) : LayoutParams(WRAP_CONTENT, WRAP_CONTENT)
    override fun generateDefaultLayoutParams(): LayoutParams = Params(LayoutStyle())
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val frame = SharedFrames.measureChildren(this)
        setMeasuredDimension(frame?.width() ?: 0, frame?.height() ?: 0)
    }
    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        SharedFrames.layoutChildren(this)
    }
}
