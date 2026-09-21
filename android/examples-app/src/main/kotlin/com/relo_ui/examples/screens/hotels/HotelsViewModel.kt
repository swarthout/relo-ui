package com.relo_ui.examples.screens.hotels

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

class HotelsViewModel(repository: DemoRepository) :
    ScreenViewModel("travel-hotels", repository, setOf("tripSearch", "hotelRooms")) {
    init {
        runtime.action("hotels.search") { payload: JsonElement ->
            repository.post("/api/hotels.search", payload)
        }
    }
}
