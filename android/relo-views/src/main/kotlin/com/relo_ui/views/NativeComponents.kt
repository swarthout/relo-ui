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

    fun setVisible(visible: Boolean) {}
}

interface NativeContainerViewAdapter<P : Any> : NativeViewAdapter<P> { val childContainer: android.view.ViewGroup }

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

    fun hostingChildren(maximum: Int): NativeComponent<P> = apply { registration.children(maximum) }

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

/** Bounded geometry markers for child-hosting adapters; never execute behavior. */
fun nativeLayoutParts(root: View, name: String): List<View> {
    val result = mutableListOf<View>()
    fun visit(view: View) {
        if(view.visibility!=View.VISIBLE || result.size>=64)return
        if(view.getTag(R.id.relo_layout_part)==name)result+=view
        else if(view is android.view.ViewGroup)for(index in 0 until view.childCount)visit(view.getChildAt(index))
    }
    visit(root);return result
}
