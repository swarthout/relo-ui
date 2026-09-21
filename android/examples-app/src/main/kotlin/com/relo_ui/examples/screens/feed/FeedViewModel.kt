package com.relo_ui.examples.screens.feed

import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.serialization.json.JsonElement

class FeedViewModel(repository: DemoRepository) :
    ScreenViewModel("social-feed", repository, setOf("profile", "comments")) {
    init {
        runtime.action("feed.like") { payload: JsonElement ->
            repository.post("/api/feed.like", payload)
        }
    }
}
