package com.relo_ui.examples.screens.settings

import com.relo_ui.examples.data.DemoRepository
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement

@Serializable data class AccountSettings(val name: String, val notifications: Boolean)

/** Typed app service: the Relo binding is independent of the HTTP representation. */
class SettingsService(private val repository: DemoRepository) {
    suspend fun save(draft: AccountSettings): AccountSettings {
        val response = repository.post("/api/settings.save", Json.encodeToJsonElement(draft))
        return Json.decodeFromJsonElement(response)
    }
}
