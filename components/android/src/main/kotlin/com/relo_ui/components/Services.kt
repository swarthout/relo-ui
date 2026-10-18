package com.relo_ui.components

import com.relo_ui.core.*
import com.relo_ui.views.ViewRuntime
import kotlinx.serialization.json.*
import java.text.Normalizer
import java.text.SimpleDateFormat
import java.util.*

private fun invalid(message:String):Nothing=throw ReloError("invalidArguments",message)
private fun obj(value:JsonElement)=value as? JsonObject?:invalid("Expected record")
private fun str(value:JsonElement)= (value as? JsonPrimitive)?.takeIf {it.isString}?.content?:invalid("Expected string")
private fun num(value:JsonElement)= (value as? JsonPrimitive)?.takeUnless {it.isString}?.doubleOrNull?.takeIf {it.isFinite()}?:invalid("Expected number")
private fun bool(value:JsonElement)=(value as? JsonPrimitive)?.takeUnless {it.isString}?.booleanOrNull?:invalid("Expected boolean")
private fun list(value:JsonElement)=value as? JsonArray?:invalid("Expected list")
private fun optional(args:JsonObject,key:String)=args[key]?.takeUnless {it==JsonNull}?.let(::str)
private fun arguments(value:JsonElement,vararg keys:String):JsonObject=obj(value).also {if(it.keys.any {it !in keys})invalid("Unknown action argument")}
private fun id(value:JsonElement):String=if(value is JsonPrimitive&&value.isString){if(value.content.toByteArray().size>256)invalid("ID limit");"s:"+value.content}else "n:"+num(value)
private fun locale(args:JsonObject):Locale {val name=optional(args,"locale")?:"en_US";if(!name.matches(Regex("[A-Za-z0-9_-]{1,64}")))invalid("Invalid locale");return Locale.forLanguageTag(name.replace('_','-'))}

object ComponentServices {
    private val utc=TimeZone.getTimeZone("UTC")
    private fun calendar()=GregorianCalendar(utc,Locale.US).apply {gregorianChange=Date(Long.MIN_VALUE);isLenient=false}
    private fun iso(date:Date):String=SimpleDateFormat("yyyy-MM-dd",Locale.US).apply {timeZone=utc;calendar=calendar()}.format(date)
    private fun date(value:String):Date {
        if(!value.matches(Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}"))||value.take(4).toInt() !in 1..9998)invalid("Expected ISO date")
        val formatter=SimpleDateFormat("yyyy-MM-dd",Locale.US).apply {timeZone=utc;calendar=calendar();isLenient=false}
        return try {formatter.parse(value)?.takeIf {iso(it)==value}?:invalid("Invalid date")}catch(e:Exception){invalid("Invalid date")}
    }
    fun calendarPage(input:JsonElement):JsonElement {
        val a=arguments(input,"month","locale","weekStart","today","min","max");val month=optional(a,"month")?:invalid("Month required");val first=date("$month-01");val c=calendar().apply {time=first};if(c.get(Calendar.YEAR) !in 2..9997)invalid("Month boundary")
        val start=a["weekStart"]?.let(::num)?:0.0;if(start !in 0.0..6.0||start%1!=0.0)invalid("Week start limit")
        val minimum=optional(a,"min")?.let(::date);val maximum=optional(a,"max")?.let(::date);if(minimum!=null&&maximum!=null&&minimum>maximum)invalid("Invalid limits")
        val today=optional(a,"today");today?.let(::date);val loc=locale(a)
        fun shifted(days:Int=0,months:Int=0):Date=(c.clone() as Calendar).apply {add(Calendar.MONTH,months);add(Calendar.DAY_OF_MONTH,days)}.time
        val previous=shifted(months=-1);val next=shifted(months=1);val offset=(c.get(Calendar.DAY_OF_WEEK)-1-start.toInt()+7)%7
        // Formatters and the day cursor are local to this call. Reusing them
        // across 42 cells avoids repeated ICU setup without sharing mutable state.
        val isoFormatter = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = utc
            calendar = calendar()
        }
        val title = SimpleDateFormat("MMMM yyyy", loc).apply {
            timeZone = utc
            calendar = calendar()
        }.format(first)
        val dayLabel = java.text.DateFormat.getDateInstance(java.text.DateFormat.FULL, loc).apply {
            timeZone = utc
            calendar = calendar()
        }
        val previousKey = isoFormatter.format(previous)
        val nextKey = isoFormatter.format(next)
        val symbols = java.text.DateFormatSymbols(loc).shortWeekdays
        val cursor = (c.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, -offset) }
        val days = (0..41).map {
            val day = cursor.time
            val key = isoFormatter.format(day)
            val result = buildJsonObject {
                put("id", key)
                put("date", key)
                put("text", cursor.get(Calendar.DAY_OF_MONTH).toString())
                put("label", dayLabel.format(day))
                put("outside", cursor.get(Calendar.MONTH) != c.get(Calendar.MONTH))
                put("today", key == today)
                put("disabled", minimum != null && day < minimum || maximum != null && day > maximum)
            }
            cursor.add(Calendar.DAY_OF_MONTH, 1)
            result
        }
        return buildJsonObject {
            put("month", month)
            put("title", title)
            put("previousMonth", previousKey.take(7))
            put("nextMonth", nextKey.take(7))
            put("canPrevious", previousKey.take(4).toInt() >= 2 && (minimum == null || shifted(days = -1) >= minimum))
            put("canNext", nextKey.take(4).toInt() <= 9997 && (maximum == null || next <= maximum))
            put("weekdays", JsonArray((0..6).map { i -> buildJsonObject {
                put("id", i)
                put("label", symbols[(i + start.toInt()) % 7 + 1].take(1))
            } }))
            put("days", JsonArray(days))
        }
    }
    fun select(input:JsonElement):JsonElement {
        val a=arguments(input,"value","item","mode","required");val item=a["item"]?:invalid("Item required");id(item);val value=a["value"]?:JsonNull;val mode=optional(a,"mode")?:"single";val required=a["required"]?.let(::bool)?:false
        return when(mode) {
            "single"->{if(value!=JsonNull)id(value);if(value==item&&!required)JsonNull else item}
            "multiple"->{val rows=list(value).toMutableList();if(rows.size>256||rows.map(::id).toSet().size!=rows.size)invalid("Invalid multiple selection");if(item in rows){if(!required||rows.size>1)rows.remove(item)}else{if(rows.size==256)invalid("Selection limit");rows+=item};JsonArray(rows)}
            "range"->{val chosen=str(item);date(chosen);val record=if(value==JsonNull)JsonObject(emptyMap())else obj(value);if(record.keys.any {it !in setOf("start","end")})invalid("Invalid range");val start=optional(record,"start");val end=optional(record,"end");start?.let(::date);end?.let {date(it);if(start==null||start>end)invalid("Invalid range")};if(start!=null&&end==null)buildJsonObject {put("start",minOf(start,chosen));put("end",maxOf(start,chosen))}else buildJsonObject {put("start",chosen);put("end",JsonNull)}}
            else->invalid("Unknown selection mode")
        }
    }
    fun query(input:JsonElement):JsonElement {
        val a=arguments(input,"query","items","locale");val query=str(a["query"]?:invalid("Query required"));val items=list(a["items"]?:invalid("Items required"));if(query.toByteArray().size>1024||items.size>5000)invalid("Query size limit");val loc=locale(a)
        fun folded(s:String)=Normalizer.normalize(s.lowercase(loc),Normalizer.Form.NFD).replace(Regex("\\p{M}+"),"")
        val needle=folded(query);val ids=mutableSetOf<String>()
        return JsonArray(items.mapIndexedNotNull {index,item->val row=obj(item);if(!ids.add(id(row["id"]?:invalid("ID required"))))invalid("Duplicate ID");val label=str(row["label"]?:invalid("Label required"));if(label.toByteArray().size>1024)invalid("Label limit");val keywords=row["keywords"]?.let {val list=list(it);if(list.size>64)invalid("Keywords limit");list.map(::str).joinToString(" ")}?:"";if(keywords.toByteArray().size>4096)invalid("Keywords size limit");val text=folded("$label $keywords");if(needle.isEmpty()||needle in text)Triple(if(needle.isEmpty()||text.startsWith(needle))0 else 1,index,item)else null}.sortedWith(compareBy({it.first},{it.second})).map {it.third})
    }
    private fun toastItem(value:JsonElement):JsonObject {
        val row=obj(value);if(row.keys.any {it !in setOf("id","title","description","duration","active")})invalid("Invalid toast field");val key=row["id"]?:invalid("Toast ID required");id(key);val title=optional(row,"title")?:"";val description=optional(row,"description")?:"";val duration=row["duration"]?.let(::num)?:5000.0;row["active"]?.let(::bool);if(title.toByteArray().size>1024||description.toByteArray().size>4096||duration !in 0.0..60000.0)invalid("Toast limits")
        return buildJsonObject {put("id",key);put("title",title);put("description",description);put("duration",duration)}
    }
    private fun toastRows(value:JsonElement):MutableList<JsonObject> {val list=list(value);if(list.size>64)invalid("Toast queue limit");val rows=list.map(::toastItem);if(rows.map {id(it.getValue("id"))}.toSet().size!=rows.size)invalid("Duplicate toast ID");return rows.toMutableList()}
    private fun projected(rows:List<JsonObject>)=JsonArray(rows.mapIndexed {i,row->JsonObject(row+("active" to JsonPrimitive(i<3)))})
    fun toastPush(input:JsonElement):JsonElement {val a=arguments(input,"value","item");val rows=toastRows(a["value"]?:JsonArray(emptyList()));val item=toastItem(a["item"]?:invalid("Toast item required"));val index=rows.indexOfFirst {it["id"]==item["id"]};if(index>=0)rows[index]=item else {if(rows.size>=64)invalid("Toast queue limit");rows+=item};return projected(rows)}
    fun toastRemove(input:JsonElement):JsonElement {
        val a=arguments(input,"value","id","ids")
        if((a["id"]==null)==(a["ids"]==null))invalid("Provide id or ids")
        val ids=a["id"]?.let {listOf(it)}?:list(a.getValue("ids"))
        if(ids.size>64)invalid("Toast removal limit")
        val keys=ids.map(::id).toSet()
        return projected(toastRows(a["value"]?:JsonArray(emptyList())).filter {id(it.getValue("id")) !in keys})
    }
}
object ReloUIComponents {
    fun install(runtime:ReloRuntime) {
        runtime.action("uiCalendar.page") {input:JsonElement->ComponentServices.calendarPage(input)}
        runtime.action("uiSelection.change") {input:JsonElement->ComponentServices.select(input)}
        runtime.action("uiQuery.match") {input:JsonElement->ComponentServices.query(input)}
        runtime.action("uiToast.push") {input:JsonElement->ComponentServices.toastPush(input)}
        runtime.action("uiToast.remove") {input:JsonElement->ComponentServices.toastRemove(input)}
        if(runtime is ViewRuntime)installViews(runtime)
    }
}
