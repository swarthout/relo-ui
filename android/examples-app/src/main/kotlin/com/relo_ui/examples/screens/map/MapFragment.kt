package com.relo_ui.examples.screens.map

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class MapFragment : ReloScreenFragment() {
    override val screenTitle = "Native map"

    override fun createScreenModel(dependencies: ExamplesModel) =
        MapViewModel(dependencies.repository)
}
