package com.relo_ui.examples

import androidx.lifecycle.ViewModel
import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.data.FavoritesRepository

/** Only app-wide dependencies live here. Each Fragment owns its screen ViewModel. */
class ExamplesModel : ViewModel() {
    val repository = DemoRepository()
    val favorites = FavoritesRepository(repository)
}
