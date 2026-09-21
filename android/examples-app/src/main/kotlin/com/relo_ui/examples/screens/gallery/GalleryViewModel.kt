package com.relo_ui.examples.screens.gallery

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.relo_ui.examples.data.DemoRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

data class ExampleLink(val id: String, val title: String, val description: String)

data class GalleryState(val examples: List<ExampleLink> = emptyList(), val error: String? = null)

class GalleryViewModel(private val repository: DemoRepository) : ViewModel() {
    private val mutableState = MutableStateFlow(GalleryState())
    val state = mutableState.asStateFlow()
    private var loading: Job? = null

    init {
        load()
    }

    fun load() {
        if (loading?.isActive == true) return
        loading =
            viewModelScope.launch {
                try {
                    val response =
                        repository.get("/examples").jsonObject.getValue("examples").jsonArray
                    val links =
                        response.map {
                            val item = it.jsonObject
                            ExampleLink(
                                item.getValue("id").jsonPrimitive.content,
                                item.getValue("title").jsonPrimitive.content,
                                item.getValue("description").jsonPrimitive.content,
                            )
                        }
                    mutableState.value = GalleryState(examples = links)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    mutableState.value =
                        GalleryState(error = error.message ?: "Unable to load examples")
                }
            }
    }
}
