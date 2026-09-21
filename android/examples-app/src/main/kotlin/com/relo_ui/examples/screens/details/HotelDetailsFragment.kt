package com.relo_ui.examples.screens.details

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class HotelDetailsFragment : ReloScreenFragment() {
    override val screenTitle = "Shared hotel details"

    override fun createScreenModel(dependencies: ExamplesModel) =
        HotelDetailsViewModel(
            dependencies.repository,
            arguments?.getString("resourceId") ?: "garden-house",
            dependencies.favorites,
        )
}
