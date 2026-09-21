package com.relo_ui.examples.screens.feed

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class FeedFragment : ReloScreenFragment() {
    override val screenTitle = "Social feed"

    override fun createScreenModel(dependencies: ExamplesModel) =
        FeedViewModel(dependencies.repository)
}
