package com.relo_ui.core

import kotlinx.serialization.json.*
import kotlin.math.*
import com.relo_ui.internal.rust.mergeTheme
import com.relo_ui.internal.rust.expandTheme

/** Scoped portable data, with a finite recipe vocabulary. */
data class DocumentTheme(val colors: JsonObject=JsonObject(emptyMap()), val radii: JsonObject=JsonObject(emptyMap()), val fonts: JsonObject=JsonObject(emptyMap()), val recipes: JsonObject=JsonObject(emptyMap()),val motion:MotionPolicy=MotionPolicy.System) {
    private fun rustValue()=buildJsonObject {put("colors",colors);put("radii",radii);put("fonts",fonts);put("recipes",recipes)}
    fun merging(tokens:JsonObject):DocumentTheme {
        val v=Json.parseToJsonElement(rustCall {mergeTheme(rustValue().toString(),tokens.toString())}).jsonObject
        return DocumentTheme(v.getValue("colors").jsonObject,v.getValue("radii").jsonObject,v.getValue("fonts").jsonObject,v.getValue("recipes").jsonObject)
    }
    internal fun legacyMerging(tokens:JsonObject):DocumentTheme {
        if(tokens.keys.any { it !in setOf("colors","radii","fonts","recipes") })fail("Unknown theme field")
        val families=mapOf("colors" to colors.toMutableMap(),"radii" to radii.toMutableMap(),"fonts" to fonts.toMutableMap(),"recipes" to recipes.toMutableMap())
        for((family,entries)in tokens) {
            val record=entries.record();if(record.size>128)fail("Theme dictionary limit")
            for((name,item)in record) {
                if(!name.matches(Regex("[a-z][a-z0-9-]{0,63}")))fail("Invalid theme token")
                val value=when(family) {
                    "colors"->{val variants=if(item is JsonObject)item else JsonObject(mapOf("light" to item,"dark" to item));if(variants.isEmpty()||variants.keys.any {it !in setOf("light","dark")}||variants.values.any {!it.string().matches(Regex("#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?"))})fail("Invalid theme color");variants}
                    "radii","fonts"->{val n=item.number();if(n !in 0.0..256.0||family=="fonts"&&n<8)fail("Invalid theme geometry");item}
                    "recipes"->{val buckets=item.record();if(buckets.isEmpty()||buckets.keys.any {it !in setOf("base","selected","expanded","pressed","focused","invalid","disabled")})fail("Invalid recipe states");buckets.values.forEach {recipeClasses(it)};item}
                    else->fail("Unknown theme family")
                };families.getValue(family)[name]=value
            }
        }
        return DocumentTheme(JsonObject(families.getValue("colors")),JsonObject(families.getValue("radii")),JsonObject(families.getValue("fonts")),JsonObject(families.getValue("recipes")))
    }
    fun expand(classes:String,control:Boolean=true):String = rustCall {expandTheme(rustValue().toString(),classes,control)}
    internal fun legacyExpand(classes:String,control:Boolean=true):String {
        val base=mutableListOf<String>();val states=mutableListOf<String>();val utilities=mutableListOf<String>()
        for(token in classes.split(Regex("\\s+")).filter {it.isNotEmpty()}) {
            val recipe=recipes[token] as? JsonObject
            if(recipe==null)utilities+=token else {
                recipe["base"]?.let {base+=recipeClasses(it)}
                if(control)for(state in listOf("selected","expanded","pressed","focused","invalid","disabled"))recipe[state]?.let {states+=recipeClasses(it).split(' ').filter {it.isNotEmpty()}.map {"$state:$it"}}
            }
        };return (base+states+utilities).joinToString(" ")
    }
    internal fun validateTokens(classes:String) {
        for(full in classes.split(Regex("\\s+"))) {val token=full.substringAfterLast(':');for(prefix in listOf("text-","bg-","border-","rounded-","font-"))if(token.startsWith(prefix+"rc-")){val name=token.removePrefix(prefix);if(name !in (when(prefix){"rounded-"->radii;"font-"->fonts;else->colors}))fail("Undefined scoped token: $name")};if(token.startsWith("rc-")&&token !in recipes)fail("Undefined recipe: $token")}
    }
}
private fun recipeClasses(value:JsonElement):String {
    val fields=value.record();if(fields.size>12)fail("Recipe property limit")
    return fields.toSortedMap().map {(key,item)->when(key) {
        "foreground","background","borderColor","radius","font"->{val name=item.string();if(!name.matches(Regex("[a-z][a-z0-9-]{0,63}")))fail("Invalid recipe token");mapOf("foreground" to "text","background" to "bg","borderColor" to "border","radius" to "rounded","font" to "font").getValue(key)+"-"+name}
        "opacity"->{val n=item.number();if(n !in 0.0..1.0)fail("Invalid opacity");"opacity-${(n*100).roundToInt()}"}
        "borderWidth"->{val n=item.number();if(n !in listOf(0.0,1.0,2.0))fail("Invalid border width");if(n==1.0)"border"else"border-${n.toInt()}"}
        "weight"->{val name=item.string();if(name !in setOf("normal","medium","semibold","bold"))fail("Invalid weight");"font-$name"}
        else->fail("Unknown recipe property")
    }}.joinToString(" ")
}
internal fun validatePrimitive(tag:String,v:Map<String,JsonElement>) {
    fun n(name:String,default:Double)=v[name]?.number()?:default
    fun choice(name:String,vararg values:String){v[name]?.let {if(it.string() !in values)fail("Invalid $tag.$name")}}
    choice("semantics","none","heading","table","row","cell","columnHeader","rowHeader")
    if(tag=="Column"&&"columns" in v&&(v["semantics"]!=JsonPrimitive("table")||n("columns",3.0) !in 1.0..32.0))fail("Columns require bounded table scope")
    when(tag) {
        "Icon"->{if(("name" in v)==("paths" in v))fail("Icon requires exactly one of name or paths")
            v["paths"]?.let {IconGeometry.cached(it.list().map {it.string()});v["viewBox"]?.let {val box=it.list().map {it.number()};if(box.size!=4||box.any {abs(it)>4096}||box[2]<1||box[3]<1)fail("Invalid icon viewBox")};if(n("strokeWidth",2.0) !in 0.0..32.0)fail("Stroke width limit");choice("fill","none","currentColor");choice("stroke","none","currentColor");choice("lineCap","round","butt","square");choice("lineJoin","round","miter","bevel");choice("fillRule","nonzero","evenodd")}
            if("paths" !in v && v.keys.any {it in setOf("viewBox","strokeWidth","fill","stroke","lineCap","lineJoin","fillRule")})fail("Path appearance requires paths")
        }
        "Theme"->v["tokens"]?.let {DocumentTheme().merging(it.record())}
        "View"->v["part"]?.let {val part=it.string();if(part.length>64||!Regex("[a-z][a-z0-9-]*").matches(part))fail("Invalid layout part")}
        "Text"->choice("live","off","polite","assertive")
        "Image"->choice("placeholder","default","none")
        "Direction"->choice("value","ltr","rtl")
        "Grid"->{if(n("columns",1.0) !in 1.0..32.0)fail("Grid column limit");if(abs(n("gap",0.0))>4096||n("gap",0.0)<0)fail("Grid gap limit")}
        "Popup"->{v["detents"]?.let {val list=it.list().map {it.number()};if(v["mode"]!=JsonPrimitive("edge")||v["side"]?.string() !in setOf(null,"top","bottom")||list.size !in 1..8||list.any {it !in 0.1..1.0}||list.zipWithNext().any {it.first>=it.second}||n("detent",0.0)>=list.size)fail("Invalid popup detents")};if("detent" in v&&"detents" !in v)fail("Detent requires detents");choice("mode","modal","anchored","edge","notification");choice("side","top","bottom","left","right");if(v["mode"]==JsonPrimitive("anchored")&&v["anchor"]?.string().isNullOrEmpty())fail("Anchored Popup requires local ref")}
        "Checkable"->{choice("role","checkbox","radio","switch","toggle");if(v["value"]!=null&&v["value"]!=JsonNull)v["value"]!!.bool()}
        "Pressable"->choice("role","button","link","tab","menuitem","radio")
        "SelectionGroup"->{choice("mode","single","multiple","focus");choice("orientation","horizontal","vertical","grid");if(n("columns",1.0) !in 1.0..32.0)fail("Focus grid column limit");choice("activation","automatic","manual")}
        "TextField","TextArea"->choice("presentation","labeled","editor")
        "Divider"->choice("orientation","horizontal","vertical")
        "Gesture"->{choice("kind","longPress","drag");if(n("duration",0.5) !in 0.0..2.0)fail("Gesture duration limit")}
        "Scroll"->{choice("pageExtent","content","viewport");if(v["pageExtent"]==JsonPrimitive("viewport")&&v["paging"]!=JsonPrimitive(true))fail("Viewport pages require paging");choice("follow","none","end");if(v["follow"]==JsonPrimitive("end")&&v["axis"]==JsonPrimitive("horizontal"))fail("Follow requires vertical Scroll")}
        "Scrollbar"->{choice("axis","vertical","horizontal");if(n("value",0.0) !in 0.0..1.0||n("thumbFraction",1.0) !in 0.0..1.0||n("thumbFraction",1.0)<=0)fail("Invalid scrollbar geometry")}
        "Split"->{choice("orientation","horizontal","vertical");val min=n("min",10.0);val max=n("max",90.0);if(min<0||max>100||min>=max||n("value",50.0) !in min..max)fail("Invalid splitter")}
        "Range","Meter"->{val min=n("min",0.0);val max=n("max",100.0);if(min>=max||abs(min)>1e6||abs(max)>1e6)fail("Invalid range bounds");val value=v["value"]
            if(tag=="Range"){val step=n("step",1.0);if(step<=0||step>max-min)fail("Invalid step");val list=if(value is JsonArray)value else JsonArray(listOf(value?:JsonPrimitive(min)));val numbers=list.map {it.number()};if(numbers.size !in 1..2||numbers.any {it !in min..max}||numbers.size==2&&numbers[0]>numbers[1])fail("Invalid range value")}
            else if(value!=null&&value!=JsonNull&&value.number() !in min..max)fail("Invalid progress")
        }
        "RichText"->v["runs"]?.let {val runs=it.list();if(runs.size>512)fail("RichText run limit");for(item in runs){val run=item.record();if(run.keys.any {it !in setOf("text","bold","italic","code","url")}||run["text"]==null)fail("Invalid rich text run");run.getValue("text").string();for(flag in listOf("bold","italic","code"))run[flag]?.bool();run["url"]?.let {val uri=try {java.net.URI(it.string())}catch(e:Exception){fail("Invalid link")};if(uri.scheme?.lowercase() !in setOf("https","mailto"))fail("Unsafe rich text link")}}}
    }
}
