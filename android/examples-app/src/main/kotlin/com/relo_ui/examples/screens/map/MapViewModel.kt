package com.relo_ui.examples.screens.map

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.registerMapComponent
import com.relo_ui.examples.ui.ScreenViewModel

class MapViewModel(repository: DemoRepository) : ScreenViewModel("map", repository, emptySet()) {
    init {
        runtime.registerMapComponent()
    }
}
