package com.relo_ui.examples.screens.explore

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.data.FavoritesRepository
import com.relo_ui.examples.registerRatingComponent
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

class ExploreViewModel(repository: DemoRepository, private val favorites: FavoritesRepository) :
    ScreenViewModel("shared-explore", repository, setOf("filters", "hotel")) {
    init {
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
