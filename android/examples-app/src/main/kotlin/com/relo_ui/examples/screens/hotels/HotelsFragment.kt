package com.relo_ui.examples.screens.hotels

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class HotelsFragment : ReloScreenFragment() {
    override val screenTitle = "Hotel search"

    override fun createScreenModel(dependencies: ExamplesModel) =
        HotelsViewModel(dependencies.repository)
}
