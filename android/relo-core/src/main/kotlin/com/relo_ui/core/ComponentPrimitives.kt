package com.relo_ui.core

import kotlinx.serialization.json.*
import com.relo_ui.internal.rust.mergeTheme
import com.relo_ui.internal.rust.expandTheme

/** Native values for the scoped theme compiled by Rust. */
data class DocumentTheme(val colors:JsonObject=JsonObject(emptyMap()),val radii:JsonObject=JsonObject(emptyMap()),val fonts:JsonObject=JsonObject(emptyMap()),val recipes:JsonObject=JsonObject(emptyMap()),val motion:MotionPolicy=MotionPolicy.System) {
    private fun rustValue()=buildJsonObject {put("colors",colors);put("radii",radii);put("fonts",fonts);put("recipes",recipes);put("motion",motion.name.lowercase())}
    fun merging(tokens:JsonObject):DocumentTheme {
        val v=Json.parseToJsonElement(rustCall {mergeTheme(rustValue().toString(),tokens.toString())}).jsonObject
        return DocumentTheme(v.getValue("colors").jsonObject,v.getValue("radii").jsonObject,v.getValue("fonts").jsonObject,v.getValue("recipes").jsonObject,motion)
    }
    fun expand(classes:String,control:Boolean=true):String=rustCall {expandTheme(rustValue().toString(),classes,control)}
}
