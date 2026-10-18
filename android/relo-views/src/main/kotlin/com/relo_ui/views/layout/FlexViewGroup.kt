package com.relo_ui.views.layout

import android.content.Context
import android.view.View
import android.view.ViewGroup
import com.relo_ui.views.R
import com.relo_ui.views.MotionPresentation
import com.relo_ui.core.layout.FlexLayout
import com.relo_ui.core.layout.LayoutStyle
import com.relo_ui.core.layout.Length
import kotlin.math.roundToInt

/** Android measurement bridge; distribution and placement live in the JVM-only engine. */
internal class FlexViewGroup(context: Context, private val row: Boolean) : ViewGroup(context) {
    var style = LayoutStyle()
        set(value) {
            if (field == value) return
            field = value
            requestLayout()
        }
    var pageWidth: Int? = null
    private var placements = emptyList<Pair<View, FlexLayout.Box>>()
    private data class Specs(val width: Int, val height: Int)
    private data class Measurement(
        val width: Int, val height: Int,
        val placements: List<Pair<View, FlexLayout.Box>>,
    )
    private var pass: Any? = null
    private var appliedMeasurement: Measurement? = null
    private var measurementRevision = 0L
    private var measurements: java.util.LinkedHashMap<Specs, Measurement>? = null
    private val density
        get() = resources.displayMetrics.density

    private val horizontal
        get() = style.horizontal ?: row

    class Params(val style: LayoutStyle) : LayoutParams(WRAP_CONTENT, WRAP_CONTENT)

    override fun generateDefaultLayoutParams(): LayoutParams = Params(LayoutStyle())

    override fun requestLayout() {
        measurementRevision++
        measurements?.clear()
        appliedMeasurement = null
        super.requestLayout()
    }

    override fun onDetachedFromWindow() {
        measurements?.clear()
        appliedMeasurement = null
        super.onDetachedFromWindow()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = MeasurementPass.run { token ->
        SharedFrames.measureChildren(this)?.let { frame ->
            setMeasuredDimension(frame.width(), frame.height())
            return@run
        }
        val cache = measurements ?: java.util.LinkedHashMap<Specs, Measurement>(8, 0.75f, true)
            .also { measurements = it }
        if (pass !== token) {
            cache.clear()
            appliedMeasurement = null
            pass = token
        }
        val specs = Specs(widthMeasureSpec, heightMeasureSpec)
        val revision = measurementRevision
        val cached = if (pageWidth == null) cache[specs] else null
        if (cached != null) {
            // Restore the final child constraints, not just the parent's size:
            // a prior proposal may have changed a text child's wrapping width.
            if (appliedMeasurement !== cached)
                for ((child, box) in cached.placements) {
                    child.measure(exact(if (horizontal) box.mainSize else box.crossSize),
                        exact(if (horizontal) box.crossSize else box.mainSize))
                }
            if (revision == measurementRevision) {
                placements = cached.placements
                appliedMeasurement = cached
                setMeasuredDimension(cached.width, cached.height)
                return@run
            }
        }
        measureContent(widthMeasureSpec, heightMeasureSpec)
        if (pageWidth == null && revision == measurementRevision) {
            if (cache.size >= 8) cache.remove(cache.keys.first())
            val measured = Measurement(measuredWidthAndState, measuredHeightAndState, placements)
            cache[specs] = measured
            appliedMeasurement = measured
        }
    }

    private fun measureContent(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val presentation=getTag(R.id.relo_motion_presentation) as? MotionPresentation
        // A height animation cannot reuse placements based only on outer width:
        // animated padding/gaps and descendants may have changed their constraints.
        // Reveal keeps natural child geometry; ordinary resizing uses current bounds.
        val contentHeightSpec=if(presentation?.heightReveal==true&&!presentation.measuringNatural)MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED)else heightMeasureSpec
        pageWidth?.let { page ->
            val visible=(0 until childCount).map(::getChildAt).filter {it.visibility!=GONE}
            visible.forEach {it.measure(MeasureSpec.makeMeasureSpec(page,MeasureSpec.EXACTLY),heightMeasureSpec)}
            setMeasuredDimension(page*visible.size,resolveSize(visible.maxOfOrNull {it.measuredHeight}?:0,heightMeasureSpec));return
        }
        val widthLimit = limit(widthMeasureSpec, paddingLeft + paddingRight)
        val heightLimit = limit(contentHeightSpec, paddingTop + paddingBottom)
        val mainLimit = if (horizontal) widthLimit else heightLimit
        val crossLimit = if (horizontal) heightLimit else widthLimit
        val mainSpec = if (horizontal) widthMeasureSpec else contentHeightSpec
        val crossSpec = if (horizontal) contentHeightSpec else widthMeasureSpec
        val visible = (0 until childCount).map { getChildAt(it) }.filter { it.visibility != GONE }
        val styles = visible.map {child ->
            val original=(child.layoutParams as Params).style
            val motion=child.getTag(R.id.relo_motion_presentation) as? MotionPresentation
            if(motion==null||motion.measuringNatural)original else original.copy(width=motion.width?.let {Length.Fixed(it)}?:original.width,height=motion.height?.let {Length.Fixed(it)}?:original.height)
        }
        val items =
            visible.mapIndexed { index, child ->
                val childStyle = styles[index]
                val itemCrossLimit = availableCross(childStyle, crossLimit)
                val stretchWidth =
                    !horizontal && (childStyle.self ?: style.align) == FlexLayout.Align.Stretch
                val width =
                    (childStyle.width?.resolve(widthLimit)
                            ?: if (stretchWidth) itemCrossLimit else null)
                        ?.let { if (horizontal) it else constrainCross(it, childStyle, crossLimit) }
                val height =
                    (childStyle.height?.resolve(heightLimit) ?: childStyle.aspect?.let {ratio->width?.div(ratio)})?.let {
                        if (horizontal) constrainCross(it, childStyle, crossLimit) else it
                    }
                val initialWidth = spec(width, if (horizontal) widthLimit else itemCrossLimit)
                val initialHeight = spec(height, if (horizontal) itemCrossLimit else heightLimit)
                child.measure(initialWidth, initialHeight)
                val measuredCross =
                    (if (horizontal) child.measuredHeight else child.measuredWidth) / density
                val constrainedCross = constrainCross(measuredCross, childStyle, crossLimit)
                if (constrainedCross != measuredCross) {
                    if (horizontal) child.measure(initialWidth, exact(constrainedCross))
                    else child.measure(exact(constrainedCross), initialHeight)
                }
                val natural =
                    (if (horizontal) child.measuredWidth else child.measuredHeight) / density
                // On a scrolling (unbounded) main axis, flex-1 remains content-sized.
                val basis =
                    if (
                        mainLimit == null &&
                            childStyle.grow > 0f &&
                            childStyle.basis == Length.Fixed(0f)
                    )
                        natural
                    else
                        childStyle.basis?.resolve(mainLimit)
                            ?: (if (horizontal) width else height)
                            ?: natural
                val minimum =
                    (if (horizontal) childStyle.minWidth else childStyle.minHeight)?.resolve(
                        mainLimit
                    ) ?: 0f
                val maximum =
                    (if (horizontal) childStyle.maxWidth else childStyle.maxHeight)
                        ?.resolve(mainLimit)
                        ?.coerceAtLeast(minimum) ?: Float.POSITIVE_INFINITY
                val explicitCross = if (horizontal) childStyle.height else childStyle.width
                FlexLayout.Item(
                    basis,
                    childStyle.grow,
                    childStyle.shrink,
                    minimum,
                    maximum,
                    if (
                        explicitCross != null &&
                            (childStyle.self ?: style.align) == FlexLayout.Align.Stretch
                    )
                        FlexLayout.Align.Start
                    else childStyle.self,
                )
            }
        val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
        val result =
            FlexLayout.layout(
                items,
                FlexLayout.Config(
                    mainLimit = mainLimit,
                    exactMain = MeasureSpec.getMode(mainSpec) == MeasureSpec.EXACTLY,
                    crossLimit = crossLimit,
                    exactCross = MeasureSpec.getMode(crossSpec) == MeasureSpec.EXACTLY,
                    wrap = style.wrap,
                    mainGap = if (horizontal) style.gapX else style.gapY,
                    crossGap = if (horizontal) style.gapY else style.gapX,
                    align = style.align,
                    justify = style.justify,
                    content = style.content,
                    stretchLines = style.stretchLines,
                    reverseMain = style.reverse xor (horizontal && rtl),
                    reverseCross = style.wrapReverse xor (!horizontal && rtl),
                ),
            ) { index, main ->
                val child = visible[index]
                val childStyle = styles[index]
                val explicit =
                    (if (horizontal) childStyle.height else childStyle.width)?.resolve(crossLimit) ?: childStyle.aspect?.let {ratio->if(horizontal)main/ratio else main*ratio}
                // Columns stretch to a known width before measuring text height.
                val itemCrossLimit = availableCross(childStyle, crossLimit)
                val cross =
                    (explicit
                            ?: if (
                                !horizontal &&
                                    (childStyle.self ?: style.align) == FlexLayout.Align.Stretch
                            )
                                itemCrossLimit
                            else null)
                        ?.let { constrainCross(it, childStyle, crossLimit) }
                if (horizontal) child.measure(exact(main), spec(cross, itemCrossLimit))
                else child.measure(spec(cross, itemCrossLimit), exact(main))
                val naturalCross =
                    (if (horizontal) child.measuredHeight else child.measuredWidth) / density
                constrainCross(naturalCross, childStyle, crossLimit)
            }
        placements =
            visible.zip(result.boxes).mapIndexed { index, (child, box) ->
                val crossSize = constrainCross(box.crossSize, styles[index], crossLimit)
                val adjusted = box.copy(crossSize = crossSize)
                val width = if (horizontal) adjusted.mainSize else adjusted.crossSize
                val height = if (horizontal) adjusted.crossSize else adjusted.mainSize
                child.measure(exact(width), exact(height))
                child to adjusted
            }
        val width = if (horizontal) result.mainSize else result.crossSize
        val height = if (horizontal) result.crossSize else result.mainSize
        setMeasuredDimension(
            resolveSize(
                (width * density).roundToInt() + paddingLeft + paddingRight,
                widthMeasureSpec,
            ),
            resolveSize(
                (height * density).roundToInt() + paddingTop + paddingBottom,
                heightMeasureSpec,
            ),
        )
        presentation?.measuredHeight((height*density+paddingTop+paddingBottom)/density.toDouble())
        if(presentation?.height!=null&&!presentation.measuringNatural)setMeasuredDimension(measuredWidth,(presentation.height!!*density).roundToInt())
    }

    /** Apply cross-axis maximums before measuring intrinsic text, not after its height is fixed. */
    private fun availableCross(child: LayoutStyle, limit: Float?): Float? {
        val maximum =
            (if (horizontal) child.maxHeight else child.maxWidth)?.resolve(limit) ?: return limit
        val minimum = (if (horizontal) child.minHeight else child.minWidth)?.resolve(limit) ?: 0f
        val bound = maximum.coerceAtLeast(minimum)
        return limit?.coerceAtMost(bound) ?: bound
    }

    private fun constrainCross(value: Float, child: LayoutStyle, limit: Float?): Float {
        val minimum = (if (horizontal) child.minHeight else child.minWidth)?.resolve(limit) ?: 0f
        val maximum =
            (if (horizontal) child.maxHeight else child.maxWidth)
                ?.resolve(limit)
                ?.coerceAtLeast(minimum) ?: Float.POSITIVE_INFINITY
        return value.coerceIn(minimum, maximum)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        if (SharedFrames.layoutChildren(this)) return
        pageWidth?.let {page->val visible=(0 until childCount).map(::getChildAt).filter {it.visibility!=GONE};visible.forEachIndexed {i,child->val x=(if(layoutDirection==View.LAYOUT_DIRECTION_RTL)visible.size-1-i else i)*page;child.layout(x,0,x+page,height)};return}
        placements.forEach { (child, box) ->
            val x = if (horizontal) box.main else box.cross
            val y = if (horizontal) box.cross else box.main
            val width = if (horizontal) box.mainSize else box.crossSize
            val height = if (horizontal) box.crossSize else box.mainSize
            // Round edges, not successive gaps, to prevent cumulative pixel drift.
            child.layout(
                paddingLeft + (x * density).roundToInt(),
                paddingTop + (y * density).roundToInt(),
                paddingLeft + ((x + width) * density).roundToInt(),
                paddingTop + ((y + height) * density).roundToInt(),
            )
        }
    }

    private fun limit(spec: Int, padding: Int): Float? =
        if (MeasureSpec.getMode(spec) == MeasureSpec.UNSPECIFIED) null
        else (MeasureSpec.getSize(spec) - padding).coerceAtLeast(0) / density

    private fun exact(value: Float) =
        MeasureSpec.makeMeasureSpec((value * density).roundToInt(), MeasureSpec.EXACTLY)

    private fun spec(value: Float?, limit: Float?): Int =
        when {
            value != null -> exact(value)
            limit != null ->
                MeasureSpec.makeMeasureSpec((limit * density).roundToInt(), MeasureSpec.AT_MOST)
            else -> MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        }
}
