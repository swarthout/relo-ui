package com.relo_ui.core.layout

import com.relo_ui.core.*
import kotlin.random.Random
import org.junit.Assert.*
import org.junit.Test

class FlexLayoutTest {
    private fun check(expected: Float, actual: Float) = assertEquals(expected, actual, 0.001f)

    @Test
    fun repeatedGeometryAlwaysMeasuresCurrentIntrinsicSizes() {
        val items = listOf(FlexLayout.Item(37f), FlexLayout.Item(61f))
        val config = FlexLayout.Config(mainGap = 3f, align = FlexLayout.Align.Start)
        var calls = 0
        repeat(40) { pass ->
            val height = if (pass % 2 == 0) 13f else 29f
            val result = FlexLayout.layout(items, config) { index, main ->
                calls++
                check(items[index].basis, main)
                height
            }
            check(height, result.crossSize)
            result.boxes.forEach { check(height, it.crossSize) }
        }
        assertEquals(80, calls)
    }

    @Test
    fun callerOwnedListsCannotChangeRetainedGeometry() {
        val items = mutableListOf(FlexLayout.Item(43f))
        val config = FlexLayout.Config(mainGap = 7f)
        val first = layout(items, config)
        (first.boxes as MutableList)[0] = first.boxes[0].copy(mainSize = 999f)
        check(43f, layout(items, config).boxes[0].mainSize)
        items[0] = FlexLayout.Item(79f)
        check(79f, layout(items, config).boxes[0].mainSize)
        check(43f, layout(listOf(FlexLayout.Item(43f)), config).boxes[0].mainSize)
    }

    private fun layout(
        items: List<FlexLayout.Item>,
        config: FlexLayout.Config = FlexLayout.Config(),
    ) = FlexLayout.layout(items, config) { _, _ -> 20f }

    private fun bounded(size: Float, gap: Float = 0f) =
        FlexLayout.Config(mainLimit = size, exactMain = true, mainGap = gap)

    @Test
    fun intrinsicAndUnboundedItemsKeepTheirContentSize() {
        val result =
            layout(
                listOf(FlexLayout.Item(30f, grow = 1f), FlexLayout.Item(50f)),
                FlexLayout.Config(mainGap = 8f),
            )
        check(88f, result.mainSize)
        check(38f, result.boxes[1].main)
    }

    @Test
    fun weightedGrowthExcludesGaps() {
        val result =
            layout(
                listOf(FlexLayout.Item(0f, grow = 1f), FlexLayout.Item(0f, grow = 2f)),
                bounded(308f, 8f),
            )
        check(100f, result.boxes[0].mainSize)
        check(200f, result.boxes[1].mainSize)
    }

    @Test
    fun growthFreezesMaximumAndRedistributes() {
        val result =
            layout(
                listOf(
                    FlexLayout.Item(10f, grow = 1f, maxMain = 30f),
                    FlexLayout.Item(10f, grow = 1f),
                ),
                bounded(100f),
            )
        check(30f, result.boxes[0].mainSize)
        check(70f, result.boxes[1].mainSize)
    }

    @Test
    fun shrinkUsesOriginalBasisWeights() {
        val result = layout(listOf(FlexLayout.Item(100f), FlexLayout.Item(200f)), bounded(150f))
        check(50f, result.boxes[0].mainSize)
        check(100f, result.boxes[1].mainSize)
    }

    @Test
    fun shrinkFreezesMinimumAndRedistributes() {
        val result =
            layout(
                listOf(FlexLayout.Item(100f, minMain = 80f), FlexLayout.Item(100f)),
                bounded(100f),
            )
        check(80f, result.boxes[0].mainSize)
        check(20f, result.boxes[1].mainSize)
    }

    @Test
    fun nonshrinkingAndImpossibleMinimumsOverflowWithoutNegativeSizes() {
        val result =
            layout(
                listOf(FlexLayout.Item(100f, shrink = 0f), FlexLayout.Item(50f, minMain = 20f)),
                bounded(30f),
            )
        check(100f, result.boxes[0].mainSize)
        check(20f, result.boxes[1].mainSize)
    }

    @Test
    fun wrappingUsesHypotheticalSizeAndBothGaps() {
        val result =
            layout(
                List(3) { FlexLayout.Item(40f) },
                bounded(100f, 10f).copy(wrap = true, crossGap = 7f),
            )
        check(50f, result.boxes[1].main)
        check(27f, result.boxes[2].cross)
        check(47f, result.crossSize)
    }

    @Test
    fun oversizedWrappedItemShrinksOnItsOwnLine() {
        val result =
            layout(
                listOf(FlexLayout.Item(140f), FlexLayout.Item(30f)),
                bounded(100f).copy(wrap = true),
            )
        check(100f, result.boxes[0].mainSize)
        check(20f, result.boxes[1].cross)
    }

    @Test
    fun crossMeasureSeesFinalMainSize() {
        val result =
            FlexLayout.layout(listOf(FlexLayout.Item(100f)), bounded(50f)) { _, main ->
                check(50f, main)
                60f
            }
        check(60f, result.crossSize)
    }

    @Test
    fun justifyModesPlaceItems() {
        val expected =
            mapOf(
                FlexLayout.Justify.Start to (0f to 20f),
                FlexLayout.Justify.End to (60f to 80f),
                FlexLayout.Justify.Center to (30f to 50f),
                FlexLayout.Justify.Between to (0f to 80f),
                FlexLayout.Justify.Around to (15f to 65f),
                FlexLayout.Justify.Evenly to (20f to 60f),
            )
        expected.forEach { (mode, positions) ->
            val result =
                layout(List(2) { FlexLayout.Item(20f) }, bounded(100f).copy(justify = mode))
            check(positions.first, result.boxes[0].main)
            check(positions.second, result.boxes[1].main)
        }
    }

    @Test
    fun selfAlignmentOverridesContainer() {
        val result =
            layout(
                listOf(FlexLayout.Item(20f, align = FlexLayout.Align.End), FlexLayout.Item(20f)),
                bounded(100f).copy(crossLimit = 60f, exactCross = true),
            )
        check(40f, result.boxes[0].cross)
        check(20f, result.boxes[0].crossSize)
        check(60f, result.boxes[1].crossSize)
    }

    @Test
    fun reversedAxesMirrorGeometryWithoutChangingIdentityOrder() {
        val result =
            layout(
                List(2) { FlexLayout.Item(20f) },
                bounded(100f)
                    .copy(
                        reverseMain = true,
                        reverseCross = true,
                        crossLimit = 60f,
                        exactCross = true,
                        align = FlexLayout.Align.Start,
                    ),
            )
        check(80f, result.boxes[0].main)
        check(60f, result.boxes[1].main)
        check(40f, result.boxes[0].cross)
    }

    @Test
    fun wrappedContentDistributionAndStretch() {
        val config = bounded(30f).copy(wrap = true, crossLimit = 100f, exactCross = true)
        val items = List(2) { FlexLayout.Item(20f) }
        check(50f, layout(items, config).boxes[0].crossSize)
        val spaced =
            layout(items, config.copy(stretchLines = false, content = FlexLayout.Justify.Between))
        check(80f, spaced.boxes[1].cross)
    }

    @Test
    fun emptyExactContainerAndZeroSpaceAreFinite() {
        check(100f, layout(emptyList(), bounded(100f)).mainSize)
        layout(List(3) { FlexLayout.Item(0f, grow = 1f) }, bounded(0f)).boxes.forEach {
            check(0f, it.mainSize)
        }
    }

    @Test
    fun randomUnconstrainedDistributionConservesSpace() {
        val random = Random(81)
        repeat(400) {
            val items =
                List(random.nextInt(1, 12)) {
                    FlexLayout.Item(random.nextFloat() * 100 + 1, grow = 1f)
                }
            val available = random.nextFloat() * 1000
            val result = layout(items, bounded(available))
            check(available, result.boxes.sumOf { it.mainSize.toDouble() }.toFloat())
            result.boxes.forEach { assertTrue(it.mainSize >= 0 && it.main.isFinite()) }
        }
    }

    @Test
    fun layoutUtilitiesResolveInSourceOrderAndRejectUnsupportedSyntax() {
        val style =
            LayoutStyle.parse(
                "flex-1 grow-0 basis-1/2 gap-4 gap-x-2 w-full min-w-0 max-w-80 flex-row-reverse flex-wrap items-center self-end"
            )
        check(0f, style.grow)
        check(50f, style.basis!!.resolve(100f)!!)
        check(8f, style.gapX)
        check(16f, style.gapY)
        assertTrue(style.reverse && style.wrap)
        assertEquals(FlexLayout.Align.End, style.self)
        assertNull(style.basis!!.resolve(null))
        listOf("basis-[10px]", "grow--1", "gap-Infinity", "w-99999", "items-baseline", "gap-z-4")
            .forEach { assertFalse(it, LayoutStyle.accepts(it)) }
    }

    @Test
    fun documentValidationAcceptsNewTokensAndRejectsUnknownOnes() {
        RemoteDocument(
                "<Row class='flex-wrap gap-x-2 gap-y-3 justify-between'><Text text='Hi' class='basis-1/2 shrink-0 border rounded-lg text-foreground'/></Row>"
            )
            .let { ReloRuntime().session(it).close() }
        try {
            ReloRuntime().session(RemoteDocument("<Row class='items-baseline'/>"))
            fail("Unsupported style")
        } catch (_: ReloError) {}
    }
}
