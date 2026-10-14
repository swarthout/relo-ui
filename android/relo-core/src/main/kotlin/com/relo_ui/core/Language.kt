package com.relo_ui.core

import kotlinx.serialization.json.*

/** Safe, structured error suitable for a host fallback or an inline error message. */
class ReloError(val code: String, override val message: String, val location: String? = null) : RuntimeException(message) {
    fun value() = buildJsonObject { put("code", code); put("message", message) }
}
internal fun fail(message: String, code: String = "invalidArguments"): Nothing = throw ReloError(code, message)
internal fun JsonElement.string(): String = (this as? JsonPrimitive)?.takeIf { it.isString }?.content ?: fail("Expected string")
internal fun JsonElement.number(): Double = (this as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull?.takeIf { it.isFinite() } ?: fail("Expected finite number")
internal fun JsonElement.bool(): Boolean = (this as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull ?: fail("Expected boolean")
internal fun JsonElement.record(): JsonObject = this as? JsonObject ?: fail("Expected record")
internal fun JsonElement.list(): JsonArray = this as? JsonArray ?: fail("Expected list")
internal fun number(value: Double): JsonPrimitive = if (value.isFinite()) if (value % 1.0 == 0.0 && value >= -9007199254740991.0 && value <= 9007199254740991.0) JsonPrimitive(value.toLong()) else JsonPrimitive(value) else fail("Nonfinite number", "expressionError")
internal fun equal(a: JsonElement, b: JsonElement): Boolean = when {
    a === b -> true
    a is JsonObject && b is JsonObject -> a.keys == b.keys && a.all { (k,v) -> equal(v,b.getValue(k)) }
    a is JsonArray && b is JsonArray -> a.size == b.size && a.indices.all { equal(a[it],b[it]) }
    a is JsonPrimitive && b is JsonPrimitive && a != JsonNull && b != JsonNull && !a.isString && !b.isString && a.doubleOrNull != null && b.doubleOrNull != null -> a.number() == b.number()
    else -> a == b
}

fun evaluateExpression(source:String, values:Map<String,JsonElement> = emptyMap()):JsonElement =
    Json.parseToJsonElement(rustCall {com.relo_ui.internal.rust.evaluateExpression(source,JsonObject(values).toString())})
