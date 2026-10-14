package com.relo_ui.core

import kotlinx.serialization.json.*
import com.relo_ui.internal.rust.compileDocumentJson
import com.relo_ui.internal.rust.decodeJsonValue

fun decodeJson(source:String):JsonElement=Json.parseToJsonElement(rustCall {decodeJsonValue(source)})
internal fun snapshot(value:JsonElement):JsonElement=decodeJson(value.toString())
internal val structural=setOf("UI","Component","For","Item","Empty","Slot","Fill")

/** Native value facade. The portable plan and source parser live in Rust. */
class RemoteDocument(val source:String,data:JsonObject=JsonObject(emptyMap()),val format:Int=1) {
    val data:JsonObject=snapshot(data).record()
    init {rustCall {compileDocumentJson(envelope().toString())}}
    internal fun envelope():JsonObject=buildJsonObject {put("source",source);put("data",data);put("format",format)}
    companion object {
        fun decode(input:String):RemoteDocument {
            val envelope=Json.parseToJsonElement(rustCall {compileDocumentJson(input)}).jsonObject
            return RemoteDocument(envelope.getValue("source").jsonPrimitive.content,envelope.getValue("data").jsonObject,1)
        }
    }
}
