package com.relo_ui.views

import android.content.Context
import android.view.View
import com.relo_ui.core.*
import kotlinx.coroutines.Dispatchers
import kotlinx.serialization.*
import kotlinx.serialization.json.*

/** Factories receive the current themed Context only when an attachment creates a View. */
interface NativeViewAdapter<P : Any> {
    val view: View

    fun update(props: P)

    fun release() {}
}

internal interface ViewFactory {
    fun create(context: Context, emit: (String, JsonElement) -> Unit): NativeViewAdapter<Any>

    suspend fun command(
        adapter: NativeViewAdapter<Any>,
        name: String,
        payload: JsonElement,
    ): JsonElement
}

class NativeComponent<P : Any>
internal constructor(
    private val registration: NativeRegistration,
    private val factory: (Context, (String, JsonElement) -> Unit) -> NativeViewAdapter<P>,
) : ViewFactory {
    private val commands =
        mutableMapOf<String, suspend (NativeViewAdapter<P>, JsonElement) -> JsonElement>()

    fun event(name: String): NativeComponent<P> = apply { registration.event(name) }

    fun command(
        name: String,
        invoke: suspend (NativeViewAdapter<P>, JsonElement) -> JsonElement,
    ): NativeComponent<P> = apply {
        registration.command(name)
        if (name !in commands) commands[name] = invoke
    }

    @Suppress("UNCHECKED_CAST")
    override fun create(context: Context, emit: (String, JsonElement) -> Unit) =
        factory(context, emit) as NativeViewAdapter<Any>

    @Suppress("UNCHECKED_CAST")
    override suspend fun command(
        adapter: NativeViewAdapter<Any>,
        name: String,
        payload: JsonElement,
    ): JsonElement =
        commands[name]?.invoke(adapter as NativeViewAdapter<P>, payload)
            ?: throw ReloError("missingRef", "Unsupported command")
}

open class ViewRuntime : ReloRuntime(Dispatchers.Main.immediate) {
    fun <P : Any> viewComponent(
        name: String,
        serializer: KSerializer<P>,
        validate: (P) -> Unit = {},
        factory: (Context, (String, JsonElement) -> Unit) -> NativeViewAdapter<P>,
    ): NativeComponent<P> {
        val registration = component(name, serializer, validate)
        return NativeComponent(registration, factory).also { registration.platformAdapter = it }
    }

    inline fun <reified P : Any> viewComponent(
        name: String,
        noinline validate: (P) -> Unit = {},
        noinline factory: (Context, (String, JsonElement) -> Unit) -> NativeViewAdapter<P>,
    ) = viewComponent(name, serializer<P>(), validate, factory)
}

enum class RemoteSizing {
    Content,
    Viewport,
}
