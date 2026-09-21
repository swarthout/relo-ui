package com.relo_ui.examples.screens.details

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.data.FavoritesRepository
import com.relo_ui.examples.registerMapComponent
import com.relo_ui.examples.registerRatingComponent
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

class HotelDetailsViewModel(
    repository: DemoRepository,
    resourceId: String,
    private val favorites: FavoritesRepository,
) :
    ScreenViewModel(
        "shared-hotel-details?id=${java.net.URLEncoder.encode(resourceId, "UTF-8")}",
        repository,
        emptySet(),
    ) {
    init {
        runtime.registerMapComponent()
        runtime.registerRatingComponent()
        runtime.binding("favorites", favorites.binding)
        runtime.action("favorites.save") { payload: JsonElement -> favorites.save(payload) }
    }

    override suspend fun prepare() {
        favorites.load()
    }

    override fun onOutput(name: String, payload: JsonElement) {
        if (name == "favoriteChanged") showMessage("Favorite updated")
    }
}
