package com.relo_ui.examples.screens.explore

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class ExploreFragment : ReloScreenFragment() {
    override val screenTitle = "Shared components"

    override fun createScreenModel(dependencies: ExamplesModel) =
        ExploreViewModel(dependencies.repository, dependencies.favorites)
}
