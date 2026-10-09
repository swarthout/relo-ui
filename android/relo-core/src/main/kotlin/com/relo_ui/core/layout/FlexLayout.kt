package com.relo_ui.core.layout

import kotlin.math.max
import kotlin.math.min

/** Axis-independent flex geometry. All values use the caller's logical units. */
object FlexLayout {
    enum class Align {
        Start,
        Center,
        End,
        Stretch,
    }

    enum class Justify {
        Start,
        Center,
        End,
        Between,
        Around,
        Evenly,
    }

    data class Item(
        val basis: Float,
        val grow: Float = 0f,
        val shrink: Float = 1f,
        val minMain: Float = 0f,
        val maxMain: Float = Float.POSITIVE_INFINITY,
        val align: Align? = null,
    ) {
        init {
            require(basis.isFinite() && basis >= 0 && grow.isFinite() && grow >= 0)
            require(shrink.isFinite() && shrink >= 0 && minMain.isFinite() && minMain >= 0)
            require(maxMain >= minMain)
        }
    }

    data class Config(
        val mainLimit: Float? = null,
        val exactMain: Boolean = false,
        val crossLimit: Float? = null,
        val exactCross: Boolean = false,
        val wrap: Boolean = false,
        val mainGap: Float = 0f,
        val crossGap: Float = 0f,
        val align: Align = Align.Stretch,
        val justify: Justify = Justify.Start,
        val content: Justify = Justify.Start,
        val stretchLines: Boolean = true,
        val reverseMain: Boolean = false,
        val reverseCross: Boolean = false,
    ) {
        init {
            require(mainLimit == null || mainLimit.isFinite() && mainLimit >= 0)
            require(crossLimit == null || crossLimit.isFinite() && crossLimit >= 0)
            require(mainGap.isFinite() && mainGap >= 0 && crossGap.isFinite() && crossGap >= 0)
        }
    }

    data class Box(val main: Float, val cross: Float, val mainSize: Float, val crossSize: Float)

    data class Result(val mainSize: Float, val crossSize: Float, val boxes: List<Box>)

    /**
     * Measures cross size AFTER flexing each item's main size, so wrapped text contributes its
     * actual height. The host applies cross constraints and performs a final exact measure.
     * Unbounded axes never distribute free space or resolve percentage bases.
     */
    fun layout(items: List<Item>, config: Config, measureCross: (Int, Float) -> Float): Result {
        return SharedLayout.layout(items,config,measureCross)
    }

}
