package com.relo_ui.core

import kotlinx.serialization.json.*
import com.relo_ui.internal.rust.parseIconGeometry

/** Geometry only: no XML, resources, references, scripts or external renderer. */
data class IconCommand(val kind: Char, val values: List<Double>)
data class IconGeometry(val commands: List<IconCommand>) {
    companion object {
        fun parse(paths: List<String>): IconGeometry {
            val commands=Json.parseToJsonElement(rustCall {parseIconGeometry(paths)}).jsonArray
            return IconGeometry(commands.map {value->val c=value.jsonObject;IconCommand(c.getValue("kind").jsonPrimitive.content.single(),c.getValue("values").jsonArray.map {it.jsonPrimitive.double})})
        }
    }
}
