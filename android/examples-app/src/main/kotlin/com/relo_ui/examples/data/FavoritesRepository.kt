package com.relo_ui.examples.data

import com.relo_ui.core.HostBinding
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/** Shared host state, observed by independently owned explore and detail sessions. */
class FavoritesRepository(private val repository: DemoRepository) {
    val binding = HostBinding(JsonObject(emptyMap()))
    private var loaded = false

    suspend fun load() {
        if (loaded) return
        val state = repository.get("/api/host-state").jsonObject
        binding.update(state.getValue("favorites"))
        loaded = true
    }

    suspend fun save(payload: JsonElement): JsonElement {
        val result = repository.post("/api/favorites.save", payload).jsonObject
        val id = result.getValue("id").jsonPrimitive.content
        val favorite = buildJsonObject {
            put("saved", result.getValue("saved"))
            put("label", result.getValue("label"))
        }
        binding.update(JsonObject(binding.value.jsonObject + (id to favorite)))
        return result
    }
}
