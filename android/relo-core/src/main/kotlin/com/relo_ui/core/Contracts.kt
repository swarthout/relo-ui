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
        if (!com.relo_ui.internal.rust.validRegistrationName(name,"identifier") || !events.add(name)) invalid = "Duplicate or invalid event: $name"
    }

    fun command(name: String): NativeRegistration = apply {
        if (!com.relo_ui.internal.rust.validRegistrationName(name,"identifier") || !commands.add(name))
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
            !com.relo_ui.internal.rust.validRegistrationName(name,"action") ||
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
        if (!com.relo_ui.internal.rust.validRegistrationName(name,"binding") || name in bindings)
            errors += "Duplicate or invalid binding: $name"
        else bindings[name] = binding
    }

    fun component(name: String, decode: (Map<String, PropValue>) -> Any): NativeRegistration {
        val registration = NativeRegistration(name, decode)
        if (!com.relo_ui.internal.rust.validRegistrationName(name,"component") || name in components)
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
