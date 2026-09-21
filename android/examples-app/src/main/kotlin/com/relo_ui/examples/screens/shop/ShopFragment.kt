package com.relo_ui.examples.screens.shop

import com.relo_ui.examples.ExamplesModel
import com.relo_ui.examples.ui.ReloScreenFragment

class ShopFragment : ReloScreenFragment() {
    override val screenTitle = "Product shop"

    override fun createScreenModel(dependencies: ExamplesModel) =
        ShopViewModel(dependencies.repository, arguments?.getString("resourceId") ?: "mug-1")
}
