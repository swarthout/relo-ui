package com.relo_ui.examples.screens.chat

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class ChatFragment : ReloScreenFragment() {
    override val screenTitle = "Travel assistant"

    override fun createScreenModel(dependencies: ExamplesModel) =
        ChatViewModel(dependencies.repository)
}
