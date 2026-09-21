package com.relo_ui.examples.screens.settings

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment
import com.relo_ui.views.RemoteSizing

class SettingsFragment : ReloScreenFragment() {
    override val screenTitle = "Account settings"
    override val sizing = RemoteSizing.Content

    override fun createScreenModel(dependencies: ExamplesModel) =
        SettingsViewModel(dependencies.repository)
}
