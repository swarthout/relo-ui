package com.relo_ui.examples.screens.settings

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

class SettingsViewModel(repository: DemoRepository) :
    ScreenViewModel("settings", repository, setOf("privacy")) {
    init {
        val settingsService = SettingsService(repository)
        runtime.action<AccountSettings, AccountSettings>("settings.save") { draft ->
            settingsService.save(draft)
        }
    }

    override fun onOutput(name: String, payload: JsonElement) {
        if (name == "saved") showMessage("Settings saved")
    }
}
