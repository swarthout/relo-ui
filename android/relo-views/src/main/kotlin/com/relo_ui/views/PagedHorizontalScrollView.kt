package com.relo_ui.views

import android.content.Context
import android.os.Bundle
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.HorizontalScrollView
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt

/** Horizontal Scroll's optional native page snapping and settled-page reporting. */
internal class PagedHorizontalScrollView(context: Context) : HorizontalScrollView(context) {
    var paging = false
        set(value) {
            if (field == value) return
            field = value
            removeCallbacks(reportSettled)
            if (value) post { snapToNearest(false) }
        }
    var onPageChange: ((Int, Int) -> Unit)? = null
    var boundPage: Int? = null
        set(value) {
            if (field == value) return
            field = value
            if (value != null) post { if (paging && width > 0) scrollToPageNear(value * width) }
        }
    private var lastReported: Pair<Int, Int>? = null
    private var flung = false
    private val minimumFling = ViewConfiguration.get(context).scaledMinimumFlingVelocity
    private val reportSettled = Runnable { reportPage() }

    private val pageCount: Int
        get() = if (width <= 0 || childCount == 0) 0
        else maxOf(1, ceil(getChildAt(0).width.toDouble() / width).toInt())

    private fun nearestPage(): Int =
        if (width <= 0) 0 else (scrollX.toDouble() / width).roundToInt().coerceIn(0, maxOf(0, pageCount - 1))

    private fun pageOffset(index: Int): Int =
        (index.coerceIn(0, maxOf(0, pageCount - 1)) * width)
            .coerceAtMost(maxOf(0, (getChildAt(0)?.width ?: 0) - width))

    private fun snapToNearest(animated: Boolean) {
        if (!paging || pageCount == 0) return
        val target = pageOffset(nearestPage())
        if (animated) smoothScrollTo(target, 0) else scrollTo(target, 0)
        scheduleReport()
    }

    fun scrollToPageNear(x: Int) {
        if (!paging) { scrollTo(x, 0); return }
        if (width <= 0 || pageCount == 0) return
        scrollTo(pageOffset((x.toDouble() / width).roundToInt()), 0)
        reportPage()
    }

    private fun scheduleReport() {
        if (!paging) return
        removeCallbacks(reportSettled)
        postDelayed(reportSettled, 100)
    }

    private fun reportPage() {
        if (!paging || pageCount == 0) return
        val next = nearestPage() to pageCount
        if (next != lastReported) {
            lastReported = next
            onPageChange?.invoke(next.first, next.second)
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) flung = false
        val handled = super.onTouchEvent(event)
        if (paging && event.actionMasked in setOf(MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL) && !flung)
            post { snapToNearest(true) }
        return handled
    }

    override fun fling(velocityX: Int) {
        if (!paging) { super.fling(velocityX); return }
        flung = true
        val current = nearestPage()
        val target = if (abs(velocityX) >= minimumFling) current + if (velocityX > 0) 1 else -1 else current
        smoothScrollTo(pageOffset(target), 0)
        scheduleReport()
    }

    override fun onScrollChanged(l: Int, t: Int, oldl: Int, oldt: Int) {
        super.onScrollChanged(l, t, oldl, oldt)
        scheduleReport()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        val oldPage = if (oldw > 0) (scrollX.toDouble() / oldw).roundToInt() else 0
        super.onSizeChanged(w, h, oldw, oldh)
        if (paging && oldw > 0 && w != oldw) post { scrollToPageNear(oldPage * width) }
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if (paging && action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD && nearestPage() < pageCount - 1) {
            scrollToPageNear((nearestPage() + 1) * width)
            return true
        }
        if (paging && action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD && nearestPage() > 0) {
            scrollToPageNear((nearestPage() - 1) * width)
            return true
        }
        return super.performAccessibilityAction(action, arguments)
    }

    fun release() {
        removeCallbacks(reportSettled)
        onPageChange = null
    }
}
