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
        if (items.isEmpty())
            return Result(
                if (config.exactMain) config.mainLimit ?: 0f else 0f,
                if (config.exactCross) config.crossLimit ?: 0f else 0f,
                emptyList(),
            )
        val lines = mutableListOf<MutableList<Int>>()
        var line = mutableListOf<Int>()
        var used = 0f
        items.forEachIndexed { index, item ->
            val size = item.basis.coerceIn(item.minMain, item.maxMain)
            val addition = size + if (line.isEmpty()) 0f else config.mainGap
            if (
                config.wrap &&
                    config.mainLimit != null &&
                    line.isNotEmpty() &&
                    used + addition > config.mainLimit
            ) {
                lines += line
                line = mutableListOf()
                used = 0f
            }
            used += size + if (line.isEmpty()) 0f else config.mainGap
            line += index
        }
        lines += line
        val naturalMain =
            lines.maxOf { indices ->
                indices
                    .sumOf {
                        items[it].basis.coerceIn(items[it].minMain, items[it].maxMain).toDouble()
                    }
                    .toFloat() + config.mainGap * (indices.size - 1)
            }
        val mainSize =
            if (config.exactMain) config.mainLimit ?: naturalMain
            else min(naturalMain, config.mainLimit ?: naturalMain)
        val sizes = FloatArray(items.size)
        val crosses = FloatArray(items.size)
        val lineCrosses =
            lines
                .map { indices ->
                    val resolved =
                        distribute(
                            indices.map { items[it] },
                            mainSize - config.mainGap * (indices.size - 1),
                        )
                    indices.forEachIndexed { position, index ->
                        sizes[index] = resolved[position]
                        crosses[index] = measureCross(index, sizes[index])
                        require(crosses[index].isFinite() && crosses[index] >= 0)
                    }
                    indices.maxOf { crosses[it] }
                }
                .toMutableList()
        val naturalCross = lineCrosses.sum() + config.crossGap * (lines.size - 1)
        val crossSize =
            if (config.exactCross) config.crossLimit ?: naturalCross
            else min(naturalCross, config.crossLimit ?: naturalCross)
        if (!config.wrap && lines.size == 1) lineCrosses[0] = max(lineCrosses[0], crossSize)
        else if (config.stretchLines && crossSize > naturalCross) {
            val extra = (crossSize - naturalCross) / lines.size
            lineCrosses.indices.forEach { lineCrosses[it] += extra }
        }
        val crossFree = max(0f, crossSize - lineCrosses.sum() - config.crossGap * (lines.size - 1))
        val (crossStart, crossExtraGap) = spacing(config.content, crossFree, lines.size)
        var crossCursor = crossStart
        val boxes = arrayOfNulls<Box>(items.size)
        lines.forEachIndexed { lineIndex, indices ->
            val free =
                max(
                    0f,
                    mainSize -
                        indices.sumOf { sizes[it].toDouble() }.toFloat() -
                        config.mainGap * (indices.size - 1),
                )
            val (start, extraGap) = spacing(config.justify, free, indices.size)
            var cursor = start
            val lineCross = lineCrosses[lineIndex]
            indices.forEach { index ->
                val align = items[index].align ?: config.align
                val cross = if (align == Align.Stretch) lineCross else crosses[index]
                val offset =
                    when (align) {
                        Align.Center -> (lineCross - cross) / 2
                        Align.End -> lineCross - cross
                        else -> 0f
                    }
                val mainPosition =
                    if (config.reverseMain) mainSize - cursor - sizes[index] else cursor
                val crossPosition =
                    if (config.reverseCross) crossSize - crossCursor - offset - cross
                    else crossCursor + offset
                boxes[index] = Box(mainPosition, crossPosition, sizes[index], cross)
                cursor += sizes[index] + config.mainGap + extraGap
            }
            crossCursor += lineCross + config.crossGap + crossExtraGap
        }
        return Result(mainSize, crossSize, boxes.map { requireNotNull(it) })
    }

    /** Freeze constrained items and redistribute the remaining space among unfrozen items. */
    private fun distribute(items: List<Item>, available: Float): FloatArray {
        val sizes =
            FloatArray(items.size) {
                items[it].basis.coerceIn(items[it].minMain, items[it].maxMain)
            }
        val growing = available > sizes.sum()
        val frozen = BooleanArray(items.size)
        // A finite pass freezes at least one constrained item; otherwise the allocation is final.
        repeat(items.size + 1) {
            val free = available - sizes.sum()
            if (kotlin.math.abs(free) < 0.0001f) return sizes
            val weights =
                FloatArray(items.size) { index ->
                    if (frozen[index]) 0f
                    else if (growing) items[index].grow
                    else items[index].shrink * items[index].basis
                }
            val total = weights.sum()
            if (total == 0f) return sizes
            val proposals = FloatArray(items.size) { sizes[it] + free * weights[it] / total }
            var constrained = false
            proposals.indices.forEach { index ->
                if (!frozen[index] && weights[index] > 0f) {
                    val clamped =
                        proposals[index].coerceIn(items[index].minMain, items[index].maxMain)
                    if (clamped != proposals[index]) {
                        sizes[index] = clamped
                        frozen[index] = true
                        constrained = true
                    }
                }
            }
            if (!constrained) return proposals
        }
        return sizes
    }

    private fun spacing(justify: Justify, free: Float, count: Int): Pair<Float, Float> =
        when (justify) {
            Justify.Start -> 0f to 0f
            Justify.Center -> free / 2 to 0f
            Justify.End -> free to 0f
            Justify.Between -> 0f to if (count > 1) free / (count - 1) else 0f
            Justify.Around -> free / count / 2 to free / count
            Justify.Evenly -> free / (count + 1) to free / (count + 1)
        }
}
