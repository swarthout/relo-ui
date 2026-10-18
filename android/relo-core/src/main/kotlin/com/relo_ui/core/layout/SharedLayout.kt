package com.relo_ui.core.layout
import com.relo_ui.internal.rust.*
import com.relo_ui.core.rustCall
import kotlinx.serialization.json.*
internal object SharedLayout {
    private data class Request(val items: List<FlexLayout.Item>, val config: FlexLayout.Config)
    private data class GeometryKey(val request: Request, val cross: List<Float>)

    // Cache only immutable numbers, never views, callbacks or native handles.
    // Every layout still measures current children at Rust's proposed main sizes.
    private val mainSizes = LayoutCache<Request, List<Float>>(512, 1_048_576)
    private val geometries = LayoutCache<GeometryKey, FlexLayout.Result>(512, 2_097_152)
    private val styles = LayoutCache<String, LayoutStyle>(512, 1_048_576)

    fun layout(items: List<FlexLayout.Item>, config: FlexLayout.Config, measure: (Int, Float) -> Float): FlexLayout.Result {
        val request = Request(items.toList(), config)
        var prepared: SharedFlexMeasurements? = null
        try {
            val sizes = mainSizes.get(request) ?: prepare(request).also { prepared = it }
                .mainSizes.map(Double::toFloat).also {
                    mainSizes.put(request, it, 128 + items.size * 80)
                }
            val cross = sizes.mapIndexed(measure)
            val key = GeometryKey(request, cross)
            geometries.get(key)?.let { return it.copy(boxes = it.boxes.toList()) }
            val plan = prepared ?: prepare(request).also { prepared = it }
            val geometry = rustCall { plan.continuation.finish(cross.map(Float::toDouble)) }
            val result = FlexLayout.Result(
                geometry.mainSize.toFloat(), geometry.crossSize.toFloat(),
                geometry.boxes.map { FlexLayout.Box(it.main.toFloat(), it.cross.toFloat(), it.mainSize.toFloat(), it.crossSize.toFloat()) }
            )
            geometries.put(key, result.copy(boxes = result.boxes.toList()), 256 + items.size * 128)
            return result
        } finally {
            prepared?.continuation?.close()
        }
    }

    private fun prepare(request: Request): SharedFlexMeasurements {
        fun align(value: FlexLayout.Align) = SharedFlexAlign.entries.first { it.name.equals(value.name, true) }
        fun justify(value: FlexLayout.Justify) = SharedFlexJustify.entries.first { it.name.equals(value.name, true) }
        val c = request.config
        val config = SharedFlexConfig(
            c.mainLimit?.toDouble(), c.exactMain, c.crossLimit?.toDouble(), c.exactCross,
            c.wrap, c.mainGap.toDouble(), c.crossGap.toDouble(), align(c.align),
            justify(c.justify), justify(c.content), c.stretchLines, c.reverseMain, c.reverseCross
        )
        val input = request.items.map {
            SharedFlexItem(it.basis.toDouble(), it.grow.toDouble(), it.shrink.toDouble(),
                it.minMain.toDouble(), it.maxMain.takeIf(Float::isFinite)?.toDouble(), it.align?.let(::align))
        }
        return rustCall { prepareFlexLayout(input, config) }
    }

    fun style(classes: String): LayoutStyle {
        styles.get(classes)?.let { return it.copy() }
        val parsed = parseStyle(classes)
        styles.put(classes, parsed.copy(), classes.toByteArray(Charsets.UTF_8).size + 512)
        return parsed
    }
    private fun parseStyle(classes:String):LayoutStyle {
        val v=Json.parseToJsonElement(rustCall {parseLayoutStyle(classes)}).jsonObject
        fun length(name:String):Length?=v[name]?.takeIf {it!=JsonNull}?.jsonObject?.let {it["fixed"]?.let {Length.Fixed(it.jsonPrimitive.float)} ?: Length.Fraction(it.getValue("fraction").jsonPrimitive.float)}
        fun align(name:String)=v[name]?.takeIf {it!=JsonNull}?.jsonPrimitive?.content?.let {raw->FlexLayout.Align.entries.first {it.name.equals(raw,true)}}
        fun justify(name:String)=FlexLayout.Justify.entries.first {it.name.equals(v.getValue(name).jsonPrimitive.content,true)}
        return LayoutStyle(horizontal=v["horizontal"]?.takeIf {it!=JsonNull}?.jsonPrimitive?.boolean,reverse=v.getValue("reverse").jsonPrimitive.boolean,wrap=v.getValue("wrap").jsonPrimitive.boolean,wrapReverse=v.getValue("wrapReverse").jsonPrimitive.boolean,grow=v.getValue("grow").jsonPrimitive.float,shrink=v.getValue("shrink").jsonPrimitive.float,basis=length("basis"),width=length("width"),height=length("height"),aspect=v["aspect"]?.takeIf {it!=JsonNull}?.jsonPrimitive?.float,minWidth=length("minWidth"),minHeight=length("minHeight"),maxWidth=length("maxWidth"),maxHeight=length("maxHeight"),gapX=v.getValue("gapX").jsonPrimitive.float,gapY=v.getValue("gapY").jsonPrimitive.float,align=align("align")!!,self=align("self"),justify=justify("justify"),content=justify("content"),stretchLines=v.getValue("stretchLines").jsonPrimitive.boolean)
    }
}

/** Small synchronized LRU for platform-free, immutable layout calculations. */
private class LayoutCache<K, V>(private val capacity: Int, private val maximumBytes: Int) {
    private data class Entry<V>(val value: V, val bytes: Int)
    private val entries = java.util.LinkedHashMap<K, Entry<V>>(16, 0.75f, true)
    private var bytes = 0

    @Synchronized fun get(key: K): V? = entries[key]?.value

    @Synchronized fun put(key: K, value: V, cost: Int) {
        if (cost > maximumBytes) return
        entries.remove(key)?.let { bytes -= it.bytes }
        while (entries.isNotEmpty() && (entries.size >= capacity || bytes + cost > maximumBytes)) {
            val oldest = entries.entries.iterator()
            bytes -= oldest.next().value.bytes
            oldest.remove()
        }
        entries[key] = Entry(value, cost)
        bytes += cost
    }
}
