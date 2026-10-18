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
    override fun dispatchDraw(canvas: android.graphics.Canvas) = drawViewport(canvas) { super.dispatchDraw(canvas) }
    var paging = false
        set(value) {
            if (field == value) return
            field = value
            removeCallbacks(reportSettled)
            if (value) post { snapToNearest(false) }
        }
    var viewportPages = false
    var preparingTextLayout = false
    var onScroll: ((Double,Boolean,Double,Double)->Unit)? = null
    private var lastMetrics: List<Double> = emptyList()
    private fun reportMetrics(){if(preparingTextLayout)return;val density=resources.displayMetrics.density.toDouble();val viewport=width/density;if(viewport<=0)return;val content=maxOf(1,getChildAt(0)?.width?:0)/density;val offset=(scrollX/density).coerceIn(0.0,maxOf(0.0,content-viewport));val next=listOf(offset,content,viewport);if(next==lastMetrics)return;lastMetrics=next;post {onScroll?.invoke(offset,offset>=maxOf(0.0,content-viewport)-2,content,viewport)}}
    override fun onLayout(changed:Boolean,l:Int,t:Int,r:Int,b:Int){super.onLayout(changed,l,t,r,b);reportMetrics()}
    var onPageChange: ((Int, Int) -> Unit)? = null
    var boundPage: Int? = null
        set(value) {
            if (field == value) return
            field = value
            if (value != null) post { if (paging && width > 0) scrollToLogicalPage(value) }
        }
    private var lastReported: Pair<Int, Int>? = null
    private var flung = false
    private val minimumFling = ViewConfiguration.get(context).scaledMinimumFlingVelocity
    private val reportSettled = Runnable { reportPage() }

    private val pageCount: Int
        get() = if (width <= 0 || childCount == 0) 0
        else maxOf(1, ceil(getChildAt(0).width.toDouble() / width).toInt())

    private val reversedPages get() = viewportPages && layoutDirection == LAYOUT_DIRECTION_RTL
    private fun nearestPage(): Int {
        val physical = if(width<=0)0 else (scrollX.toDouble()/width).roundToInt().coerceIn(0,maxOf(0,pageCount-1))
        return if(reversedPages)pageCount-1-physical else physical
    }
    private fun physicalPage(index:Int) = if(reversedPages)pageCount-1-index else index
    private fun scrollToLogicalPage(index:Int) {scrollTo(pageOffset(physicalPage(index.coerceIn(0,maxOf(0,pageCount-1)))),0);reportPage()}


    private fun pageOffset(index: Int): Int =
        (index.coerceIn(0, maxOf(0, pageCount - 1)) * width)
            .coerceAtMost(maxOf(0, (getChildAt(0)?.width ?: 0) - width))

    private fun snapToNearest(animated: Boolean) {
        if (!paging || pageCount == 0) return
        val target = pageOffset(physicalPage(nearestPage()))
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
        if (preparingTextLayout || !paging) return
        removeCallbacks(reportSettled)
        postDelayed(reportSettled, 100)
    }

    private fun reportPage() {
        if (preparingTextLayout || !paging || pageCount == 0) return
        val next = nearestPage() to pageCount
        if (next != lastReported) {
            lastReported = next
            onPageChange?.invoke(next.first, next.second)
        }
    }

    override fun onMeasure(w: Int, h: Int) {
        if(viewportPages && childCount>0){var strip=getChildAt(0) as? com.relo_ui.views.layout.FlexViewGroup
            while(strip!=null&&strip.childCount==1&&strip.getChildAt(0) is com.relo_ui.views.layout.FlexViewGroup)strip=strip.getChildAt(0) as com.relo_ui.views.layout.FlexViewGroup
            strip?.pageWidth=maxOf(1,MeasureSpec.getSize(w)-paddingLeft-paddingRight)
        }
        super.onMeasure(w,h)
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
        val target = if (abs(velocityX) >= minimumFling) current + (if (velocityX > 0) 1 else -1) * (if(reversedPages)-1 else 1) else current
        smoothScrollTo(pageOffset(physicalPage(target.coerceIn(0,maxOf(0,pageCount-1)))), 0)
        scheduleReport()
    }

    override fun onScrollChanged(l: Int, t: Int, oldl: Int, oldt: Int) {
        super.onScrollChanged(l, t, oldl, oldt)
        scheduleReport(); reportMetrics()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        val oldPage = if (oldw > 0) (scrollX.toDouble() / oldw).roundToInt() else 0
        super.onSizeChanged(w, h, oldw, oldh)
        if (!preparingTextLayout && paging && oldw > 0 && w != oldw) post { scrollToPageNear(oldPage * width) }
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if (paging && action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD && nearestPage() < pageCount - 1) {
            scrollToLogicalPage(nearestPage()+1)
            return true
        }
        if (paging && action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD && nearestPage() > 0) {
            scrollToLogicalPage(nearestPage()-1)
            return true
        }
        return super.performAccessibilityAction(action, arguments)
    }

    fun release() {
        removeCallbacks(reportSettled)
        onPageChange = null; onScroll = null
    }
}
