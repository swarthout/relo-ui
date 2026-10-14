package com.relo_ui.core

import kotlinx.coroutines.*
import kotlinx.serialization.*
import kotlinx.serialization.descriptors.*
import kotlinx.serialization.json.*

/** A native prop preserves whether it came from a literal XML attribute or a binding. */
data class PropValue(val value: JsonElement, val literal: Boolean = false)

class NativeRegistration
internal constructor(val name: String, internal val decode: (Map<String, PropValue>) -> Any) {
    var platformAdapter: Any? = null
    internal val events = linkedSetOf<String>()
    internal val commands = linkedSetOf<String>()
    internal var maximumChildren = 0
    fun children(maximum: Int): NativeRegistration = apply { if (maximum !in 1..64) invalid = "Native child limit must be 1...64" else maximumChildren = maximum }
    private var invalid: String? = null

    fun event(name: String): NativeRegistration = apply {
        if (!identifier(name) || !events.add(name)) invalid = "Duplicate or invalid event: $name"
    }

    fun command(name: String): NativeRegistration = apply {
        if (!identifier(name) || !commands.add(name))
            invalid = "Duplicate or invalid command: $name"
    }

    internal fun check() {
        invalid?.let { fail(it) }
    }
}

/** Host-owned transport/router. Returning null from supports defers availability to invocation. */
interface RemoteNavigation {
    fun supports(route: String): Boolean? = null

    suspend fun navigate(route: String, payload: JsonElement, present: Boolean)

    suspend fun dismiss()
}

class HostBinding(initial: JsonElement, val setter: ((JsonElement) -> Unit)? = null) {
    var value: JsonElement = snapshot(initial)
        private set

    private val observers = linkedSetOf<() -> Unit>()

    fun update(value: JsonElement) {
        val next = snapshot(value)
        if (equal(this.value, next)) return
        this.value = next
        observers.toList().forEach { it() }
    }

    internal fun observe(callback: () -> Unit): () -> Unit {
        observers += callback
        return { observers -= callback }
    }

    internal fun write(value: JsonElement) {
        val set = setter ?: fail("Read-only host binding")
        set(value)
        update(value)
    }
}

open class ReloRuntime(val dispatcher: CoroutineDispatcher = Dispatchers.Unconfined) {
    /** Default captured by new sessions. Existing sessions have their own live policy. */
    var motionPolicy=MotionPolicy.System
    internal val actions = linkedMapOf<String, suspend (JsonElement) -> JsonElement>()
    internal val components = linkedMapOf<String, NativeRegistration>()
    internal val bindings = linkedMapOf<String, HostBinding>()
    private val errors = mutableListOf<String>()
    var navigation: RemoteNavigation? = null

    fun action(name: String, action: suspend (JsonElement) -> JsonElement): ReloRuntime = apply {
        if (
            name.split('.').size != 2 ||
                name.split('.').any { !identifier(it) || it in reserved } ||
                name in actions
        )
            errors += "Duplicate or invalid action: $name"
        else actions[name] = action
    }

    @JvmName("typedActionInferred")
    inline fun <reified I, reified O> action(
        name: String,
        noinline action: suspend (I) -> O,
    ): ReloRuntime = typedAction(name, serializer<I>(), serializer<O>(), action)

    fun <I, O> typedAction(
        name: String,
        input: KSerializer<I>,
        output: KSerializer<O>,
        action: suspend (I) -> O,
    ): ReloRuntime =
        action(name) { value: JsonElement ->
            val decoded =
                try {
                    Json.decodeFromJsonElement(input, value)
                } catch (e: SerializationException) {
                    fail("Invalid action arguments")
                }
            Json.encodeToJsonElement(output, action(decoded))
        }

    fun binding(name: String, binding: HostBinding): ReloRuntime = apply {
        if (!identifier(name) || name in reserved || name in bindings)
            errors += "Duplicate or invalid binding: $name"
        else bindings[name] = binding
    }

    fun component(name: String, decode: (Map<String, PropValue>) -> Any): NativeRegistration {
        val registration = NativeRegistration(name, decode)
        if (!identifier(name) || name in builtins || name in structural || name in components)
            errors += "Duplicate or invalid component: $name"
        else components[name] = registration
        return registration
    }

    fun <P> component(
        name: String,
        serializer: KSerializer<P>,
        validate: (P) -> Unit = {},
    ): NativeRegistration =
        component(name) { props -> decodeProps(serializer, props).also(validate) as Any }

    fun session(document: RemoteDocument): RemoteSession {
        if (errors.isNotEmpty()) fail(errors.joinToString())
        components.values.forEach { it.check() }
        return RemoteSession(this, document)
    }
}

@OptIn(ExperimentalSerializationApi::class)
fun <P> decodeProps(serializer: KSerializer<P>, props: Map<String, PropValue>): P {
    val d = serializer.descriptor
    val converted =
        props.mapValues { (name, prop) ->
            if (!prop.literal) {
                val index = d.getElementIndex(name)
                if (index < 0) fail("Unknown native prop: $name")
                val kind = d.getElementDescriptor(index).kind
                if (prop.value != JsonNull)
                    when (kind) {
                        PrimitiveKind.STRING -> prop.value.string()
                        PrimitiveKind.BOOLEAN -> prop.value.bool()
                        PrimitiveKind.INT,
                        PrimitiveKind.LONG,
                        PrimitiveKind.FLOAT,
                        PrimitiveKind.DOUBLE,
                        PrimitiveKind.SHORT,
                        PrimitiveKind.BYTE -> prop.value.number()
                        else -> Unit
                    }
                prop.value
            } else {
                val index = d.getElementIndex(name)
                if (index < 0) fail("Unknown native prop: $name")
                val field = d.getElementDescriptor(index)
                when (field.kind) {
                    PrimitiveKind.BOOLEAN ->
                        when (prop.value.string()) {
                            "true" -> JsonPrimitive(true)
                            "false" -> JsonPrimitive(false)
                            else -> fail("Expected literal boolean: $name")
                        }
                    PrimitiveKind.BYTE,
                    PrimitiveKind.SHORT,
                    PrimitiveKind.INT,
                    PrimitiveKind.LONG,
                    PrimitiveKind.FLOAT,
                    PrimitiveKind.DOUBLE -> decodeJson(prop.value.string()).also { it.number() }
                    PrimitiveKind.STRING,
                    PrimitiveKind.CHAR,
                    SerialKind.ENUM -> prop.value
                    else -> fail("Use a binding for structured prop $name")
                }
            }
        }
    return try {
        Json.decodeFromJsonElement(serializer, JsonObject(converted))
    } catch (e: SerializationException) {
        throw ReloError("invalidArguments", "Invalid ${d.serialName} props: ${e.message}")
    }
}

internal data class Builtin(
    val props: Map<String, String>,
    val required: Set<String> = emptySet(),
    val events: Set<String> = emptySet(),
    val commands: Set<String> = emptySet(),
)

internal val builtins = mapOf(
        "View" to Builtin(mapOf("part" to "string", "label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string")),
        "Row" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string")),
        "Column" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "columns" to "integer")),
        "Overlay" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string")),
        "Pressable" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "role" to "string", "selected" to "boolean", "expanded" to "boolean", "itemValue" to "any", "validationMessage" to "nullableString"), required = setOf("label"), events = setOf("press")),
        "Scroll" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "axis" to "string", "paging" to "boolean", "page" to "nonnegativeInteger", "follow" to "string", "indicators" to "boolean", "pageExtent" to "string"), events = setOf("pageChange","scroll"), commands = setOf("scrollTo")),
        "List" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "items" to "list"), required = setOf("items")),
        "Text" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "text" to "string", "maxLines" to "integer", "target" to "string", "live" to "string"), required = setOf("text")),
        "Button" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "title" to "string"), required = setOf("title"), events = setOf("press")),
        "TextField" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "autocorrect" to "boolean", "placeholder" to "string", "presentation" to "string", "description" to "nullableString", "value" to "string", "keyboard" to "string", "contentType" to "string", "validationMessage" to "nullableString", "secure" to "boolean"), events = setOf("change","submit"), commands = setOf("focus","blur")),
        "TextArea" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "autocorrect" to "boolean", "placeholder" to "string", "presentation" to "string", "description" to "nullableString", "value" to "string", "keyboard" to "string", "contentType" to "string", "validationMessage" to "nullableString"), events = setOf("change"), commands = setOf("focus","blur")),
        "Toggle" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "boolean"), events = setOf("change")),
        "Progress" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string")),
        "Divider" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "orientation" to "string", "decorative" to "boolean")),
        "Image" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "source" to "string", "fit" to "string", "placeholder" to "string"), required = setOf("source"), events = setOf("load")),
        "Icon" to Builtin(mapOf("label" to "nullableString", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "name" to "string", "paths" to "list", "viewBox" to "list", "strokeWidth" to "number", "fill" to "string", "stroke" to "string", "lineCap" to "string", "lineJoin" to "string", "fillRule" to "string")),
        "Theme" to Builtin(mapOf("tokens" to "record","motion" to "string"), required = setOf("tokens")),
        "Direction" to Builtin(mapOf("value" to "string"), required = setOf("value")),
        "Grid" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "columns" to "integer", "gap" to "number")),
        "Popup" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "boolean", "mode" to "string", "side" to "string", "anchor" to "string", "description" to "string", "dismissible" to "boolean", "detents" to "list", "detent" to "nonnegativeInteger"), required = setOf("value"), events = setOf("change","detentChange")),
        "Checkable" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "any", "role" to "string", "validationMessage" to "nullableString"), required = setOf("label","value"), events = setOf("change"), commands = setOf("focus")),
        "SelectionGroup" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "any", "mode" to "string", "orientation" to "string", "activation" to "string", "columns" to "integer"), required = setOf("value"), events = setOf("change","activate")),
        "Range" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "any", "min" to "number", "max" to "number", "step" to "number"), required = setOf("value","label"), events = setOf("change")),
        "Meter" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "any", "min" to "number", "max" to "number")),
        "Gesture" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "kind" to "string", "duration" to "number"), required = setOf("kind"), events = setOf("gesture")),
        "Split" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "value" to "number", "min" to "number", "max" to "number", "orientation" to "string"), required = setOf("value","label"), events = setOf("change")),
        "Scrollbar" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "semantics" to "string", "enabled" to "boolean", "value" to "number", "thumbFraction" to "number", "axis" to "string"), required=setOf("value","thumbFraction"), events=setOf("change")),
        "RichText" to Builtin(mapOf("label" to "string", "accessibilityHint" to "string", "enabled" to "boolean", "semantics" to "string", "runs" to "list", "text" to "string"), events = setOf("link")),
)

internal fun validateBuiltin(tag: String, props: Map<String, PropValue>): JsonObject {
    val contract = builtins.getValue(tag)
    if (!props.keys.containsAll(contract.required))
        fail("Missing required $tag prop: ${contract.required-props.keys}")
    val values =
        props.mapValues { (name, p) ->
            val type = contract.props[name] ?: fail("Unknown $tag prop: $name")
            val value =
                if (p.literal && type in setOf("boolean", "integer", "nonnegativeInteger", "number")) decodeJson(p.value.string())
                else p.value
            when (type) {
                "string" -> value.string()
                "boolean" -> value.bool()
                "integer" -> {
                    val n = value.number()
                    if (n < 1 || n > Int.MAX_VALUE || n % 1.0 != 0.0)
                        fail("Expected positive integer")
                }
                "nonnegativeInteger" -> {
                    val n = value.number()
                    if (n < 0 || n > Int.MAX_VALUE || n % 1.0 != 0.0) fail("Expected nonnegative integer")
                }
                "number" -> value.number()
                "record" -> value.record()
                "list" -> value.list()
                "nullableString" -> if (value != JsonNull) value.string()
            }
            value
        }
    if (tag in setOf("TextField", "TextArea")) {
        values["keyboard"]?.let {
            if (it.string() !in setOf("default", "email", "number", "decimal", "phone"))
                fail("Unknown keyboard")
        }
        values["contentType"]?.let {
            if (
                it.string() !in
                    setOf(
                        "none",
                        "name",
                        "email",
                        "username",
                        "password",
                        "newPassword",
                        "oneTimeCode",
                    )
            )
                fail("Unknown content type")
        }
        if (
            values["contentType"]?.let { it.string() in setOf("password", "newPassword") } ==
                true && values["secure"] != JsonPrimitive(true)
        )
            fail("Password fields require secure=true")
    }
    values["axis"]?.let {
        if (it.string() !in setOf("vertical", "horizontal")) fail("Unknown scroll axis")
    }
    if (tag == "Scroll" && values["paging"] == JsonPrimitive(true) &&
        values["axis"]?.string() != "horizontal")
        fail("Paging requires horizontal Scroll")
    if (tag == "Scroll" && values.containsKey("page") && values["paging"] != JsonPrimitive(true)) fail("Page requires paged Scroll")
    values["fit"]?.let { if (it.string() !in setOf("contain", "cover")) fail("Unknown image fit") }
    if (tag == "Icon" && values.containsKey("name") && values["name"]?.string() !in setOf("search", "heart", "heart.fill", "suitcase", "ski", "gift", "tag", "news", "shield", "bell", "menu", "back", "more", "check", "star", "circle", "person")) fail("Unknown icon")
    validatePrimitive(tag, values)
    return JsonObject(values)
}

/** Validated semantic style tokens. Native values belong to the View module. */
internal fun validateClasses(value: String, tag: String) {
    val color =
        setOf(
            "primary",
            "secondary",
            "disabled",
            "background",
            "surface",
            "accent",
            "on-accent",
            "danger",
            "on-danger",
            "surface-disabled",
            "separator",
            "foreground",
            "muted",
            "muted-foreground",
            "card",
            "card-foreground",
            "border",
            "input",
            "ring",
            "accent-foreground",
            "primary-foreground",
            "secondary-foreground",
            "destructive",
            "destructive-foreground",
            "success",
            "on-success",
            "warning",
        )
    var controlStyle: String? = null
    val motion = MotionPlan.compile(value,Int.MIN_VALUE)
    for (full in value.split(Regex("\\s+")).filter { it.isNotEmpty() }) {
        if(full in motion.recognized) {
            val token=full.substringAfterLast(':')
            if(token in motion.enter+motion.exit&&!token.startsWith("scale-")&&!token.contains("translate-")&&!token.contains("rotate-")&&!token.startsWith("origin-")) validateClasses(token,tag)
            else if(full.startsWith("motion-safe:")||full.startsWith("motion-reduce:"))validateClasses(full.substringAfter(':'),tag)
            continue
        }
        val split = full.split(':')
        if (split.size > 2) fail("Unknown style: $full")
        val c = split.last()
        if (
            split.size == 2 &&
                (split[0] !in setOf("disabled", "invalid", "focused", "pressed", "selected", "expanded") ||
                    tag !in setOf("Button", "TextField", "TextArea", "Toggle", "Pressable", "Checkable", "Range", "Split") && split[0] != "selected" ||
                    (split[0] == "invalid" && tag !in setOf("TextField", "TextArea", "Pressable", "Checkable")))
        )
            fail("Unsupported state style: $full")
        val valid =
            c.matches(Regex("(?:rc-|text-rc-|bg-rc-|border-rc-|rounded-rc-|font-rc-)[a-z0-9-]+")) || c.matches(Regex("opacity-(?:100|[0-9]{1,2})")) ||
            com.relo_ui.core.layout.LayoutStyle.accepts(c) ||
                c in
                    setOf(
                        "fill",
                        "flex-1",
                        "items-start",
                        "items-center",
                        "items-end",
                        "items-stretch",
                        "justify-start",
                        "justify-center",
                        "justify-end",
                        "justify-between",
                        "rounded-card",
                        "rounded-control",
                        "rounded-full",
                        "button-prominent",
                        "button-plain",
                        "button-bordered",
                        "input-outlined",
                        "input-filled",
                        "toggle-default",
                        "border",
                        "border-0",
                        "border-2",
                        "rounded-none",
                        "rounded-sm",
                        "rounded-md",
                        "rounded-lg",
                        "rounded-xl",
                        "rounded-2xl",
                        "shadow-sm",
                        "shadow-none",
                        "font-medium",
                        "font-semibold",
                        "font-bold",
                        "font-normal",
                        "text-left",
                        "text-center",
                        "text-right",
                        "line-through", "underline", "overflow-hidden", "aspect-square", "aspect-video", "animate-spin", "animate-pulse",
                    ) ||
                c.matches(Regex("(?:p|px|py|pt|pb|ps|pe|pl|pr)-(?:0|[1-9][0-9]{0,2})(?:\\.5)?")) ||
                c.removePrefix("font-") in
                    setOf(
                        "large-title",
                        "title",
                        "headline",
                        "body",
                        "callout",
                        "caption",
                        "button",
                    ) && c.startsWith("font-") ||
                listOf("text-", "bg-", "border-").any {
                    c.startsWith(it) && c.removePrefix(it) in color
                }
        if (!valid) fail("Unknown style: $full")
        if (c == "line-through" && tag != "Text") fail("Line-through requires Text")
        val containerUtility =
            c.startsWith("items-") ||
                c.startsWith("justify-") ||
                c.startsWith("content-") ||
                c.startsWith("gap-") ||
                c in
                    setOf(
                        "flex-row",
                        "flex-col",
                        "flex-row-reverse",
                        "flex-col-reverse",
                        "flex-wrap",
                        "flex-wrap-reverse",
                        "flex-nowrap",
                    )
        if (containerUtility && tag !in setOf("Row", "Column", "Grid", "SelectionGroup", "Theme", "Direction", "Gesture", "Split") && !(tag == "Overlay" && (c.startsWith("items-") || c.startsWith("justify-"))))
            fail("Flex container style requires Row or Column: $full")
        if (split.size == 2 && com.relo_ui.core.layout.LayoutStyle.accepts(c))
            fail("Layout cannot depend on control state: $full")
        if (c.startsWith("button-") || c.startsWith("input-") || c.startsWith("toggle-")) {
            val family = c.substringBefore('-')
            if (
                (family == "button" && tag != "Button") ||
                    (family == "input" && tag !in setOf("TextField", "TextArea")) ||
                    (family == "toggle" && tag != "Toggle")
            )
                fail("Inapplicable control style")
            if (controlStyle != null) fail("Multiple control styles")
            controlStyle = c
        }
    }
}
