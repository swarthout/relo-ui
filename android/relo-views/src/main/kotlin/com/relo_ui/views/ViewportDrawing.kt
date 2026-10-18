package com.relo_ui.views

import android.content.Context
import android.graphics.Canvas
import android.view.View
import androidx.recyclerview.widget.RecyclerView

/** clipChildren clips each child to its own bounds; a scroll body is larger
 * than its viewport. Preserve the viewport even inside overflow-visible layouts.
 */
internal inline fun View.drawViewport(canvas: Canvas, draw: () -> Unit) {
    val saved = canvas.save()
    try {
        canvas.clipRect(scrollX, scrollY, scrollX + width, scrollY + height)
        draw()
    } finally {
        canvas.restoreToCount(saved)
    }
}

internal class ViewportRecyclerView(context: Context) : RecyclerView(context) {
    override fun dispatchDraw(canvas: Canvas) = drawViewport(canvas) { super.dispatchDraw(canvas) }
}
