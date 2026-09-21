package com.relo_ui.examples.screens.shop

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

class ShopViewModel(repository: DemoRepository, resourceId: String) :
    ScreenViewModel(
        "ecommerce?id=${java.net.URLEncoder.encode(resourceId, "UTF-8")}",
        repository,
        setOf("cart"),
    ) {
    init {
        runtime.action("cart.add") { payload: JsonElement ->
            repository.post("/api/cart.add", payload)
        }
    }
}
