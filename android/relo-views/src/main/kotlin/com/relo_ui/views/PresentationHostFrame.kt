package com.relo_ui.views

import android.content.Context
import android.widget.FrameLayout

/** A platform-owned portal/list cell can host an independent shared layout root. */
internal open class PresentationHostFrame(context: Context) : FrameLayout(context) {
    var measureShared: ((Int, Int) -> Pair<Int, Int>?)? = null
    var layoutShared: (() -> Boolean)? = null

    override fun onMeasure(width: Int, height: Int) {
        measureShared?.invoke(width, height)?.let {
            setMeasuredDimension(it.first, it.second)
            return
        }
        super.onMeasure(width, height)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        if (layoutShared?.invoke() != true) super.onLayout(changed, left, top, right, bottom)
    }
}
