package com.relo_ui.core.layout
import com.relo_ui.internal.rust.*
import com.relo_ui.core.rustCall
import kotlinx.serialization.json.*
internal object SharedLayout {
    private val styles=LinkedHashMap<String,LayoutStyle>()
    private var styleBytes=0
    fun layout(items:List<FlexLayout.Item>,c:FlexLayout.Config,measure:(Int,Float)->Float):FlexLayout.Result {
        fun align(a:FlexLayout.Align)=SharedFlexAlign.entries.first {it.name.equals(a.name,true)}
        fun justify(j:FlexLayout.Justify)=SharedFlexJustify.entries.first {it.name.equals(j.name,true)}
        val config=SharedFlexConfig(c.mainLimit?.toDouble(),c.exactMain,c.crossLimit?.toDouble(),c.exactCross,c.wrap,c.mainGap.toDouble(),c.crossGap.toDouble(),align(c.align),justify(c.justify),justify(c.content),c.stretchLines,c.reverseMain,c.reverseCross)
        val input=items.map {SharedFlexItem(it.basis.toDouble(),it.grow.toDouble(),it.shrink.toDouble(),it.minMain.toDouble(),it.maxMain.takeIf {it.isFinite()}?.toDouble(),it.align?.let(::align))}
        val measured=rustCall {prepareFlexLayout(input,config)}
        try {
            val cross=measured.mainSizes.mapIndexed {i,n->measure(i,n.toFloat()).toDouble()}
            val result=rustCall {measured.continuation.finish(cross)}
            return FlexLayout.Result(result.mainSize.toFloat(),result.crossSize.toFloat(),result.boxes.map {FlexLayout.Box(it.main.toFloat(),it.cross.toFloat(),it.mainSize.toFloat(),it.crossSize.toFloat())})
        }finally {measured.continuation.close()}
    }
    @Synchronized fun style(classes:String):LayoutStyle {
        styles[classes]?.let {return it.copy()}
        val parsed=parseStyle(classes)
        val bytes=classes.toByteArray(Charsets.UTF_8).size+512
        if(styles.size>=64||styleBytes+bytes>524288){styles.clear();styleBytes=0}
        if(bytes<=524288){styles[classes]=parsed.copy();styleBytes+=bytes}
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
