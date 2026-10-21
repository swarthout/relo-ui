package com.relo_ui.views

import com.relo_ui.core.*
import com.relo_ui.internal.rust.RustMountTree
import kotlinx.serialization.json.*

/** Shared by the attachment and its RecyclerView row renderers. */
@OptIn(InternalRendererApi::class)
internal class MountPlan {
    private val engine = RustMountTree(1u)
    private data class Entry(val address: String, var materialized: Boolean)
    private val entries = mutableMapOf<String, Entry>()
    private val keys = mutableMapOf<String, String>()
    var changed: Set<String> = emptySet(); private set
    var retired: List<String> = emptyList(); private set
    var replaced = false; private set
    private fun address(node: JsonElement): String = node.jsonObject.let {
        "${it.getValue("slot").jsonPrimitive.content}:${it.getValue("generation").jsonPrimitive.content}"
    }
    fun update(session: RemoteSession, root: RenderNode, replace: Boolean) {
        val token = session.prepareMount(engine, root.id, replace)
        val result = Json.parseToJsonElement(engine.commit(token)).jsonObject
        replaced = result.getValue("replaced").jsonPrimitive.boolean
        changed = result.getValue("changed").jsonArray.map { it.jsonPrimitive.content }.toSet()
        retired = result.getValue("retired").jsonArray.map { it.jsonPrimitive.content }
        for (item in result.getValue("batch").jsonObject.getValue("operations").jsonArray) {
            val operation = item.jsonObject
            val node = operation["node"] ?: continue
            val handle = address(node)
            when (operation.getValue("op").jsonPrimitive.content) {
                "create" -> {
                    val key = operation.getValue("key").jsonPrimitive.content
                    keys[handle] = key
                    entries[key] = Entry(handle, operation.getValue("properties").jsonObject.getValue("materialized").jsonPrimitive.boolean)
                }
                "update" -> {
                    val value = operation.getValue("properties").jsonObject.getValue("set").jsonObject["materialized"]
                    if (value != null) keys[handle]?.let { entries[it]?.materialized = value.jsonPrimitive.boolean }
                }
                "retire" -> keys.remove(handle)?.let { if (entries[it]?.address == handle) entries.remove(it) }
            }
        }
    }
    fun materialized(id: String) = entries[id]?.materialized != false
    fun incarnation(id: String) = entries[id]?.address
    fun release() { entries.clear(); keys.clear(); changed = emptySet(); retired = emptyList(); engine.destroy() }
}
