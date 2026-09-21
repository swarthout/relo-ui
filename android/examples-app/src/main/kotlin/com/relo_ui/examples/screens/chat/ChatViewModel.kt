package com.relo_ui.examples.screens.chat

import androidx.lifecycle.viewModelScope
import com.relo_ui.examples.data.DemoRepository
import com.relo_ui.examples.ui.ScreenViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** The host owns transport and streaming; Relo receives complete data snapshots. */
class ChatViewModel(repository: DemoRepository) :
    ScreenViewModel("ai-chat", repository, setOf("hotel", "product")) {

    private var streaming: Job? = null

    init {
        runtime.action("chat.send") { payload: JsonElement ->
            val result = repository.post("/api/chat.send", payload)
            // Publish acceptance before the action returns and clears the local draft.
            session?.updateData(result.jsonObject.getValue("data").jsonObject)
            startStreaming()
            result
        }
    }

    override fun onSessionReady(session: com.relo_ui.core.RemoteSession) {
        // Reopening a conversation may find a response still running on the server.
        if (session.data.getValue("responding").jsonPrimitive.boolean) startStreaming()
    }

    private fun startStreaming() {
        streaming?.cancel()
        streaming =
            viewModelScope.launch {
                try {
                    do {
                        delay(150)
                        val snapshot = repository.get("/api/chat-state").jsonObject
                        session?.updateData(snapshot)
                    } while (snapshot.getValue("responding").jsonPrimitive.boolean)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    showMessage(error.message ?: "Stream interrupted")
                    session?.let { current ->
                        current.updateData(
                            JsonObject(current.data + ("responding" to JsonPrimitive(false)))
                        )
                    }
                }
            }
    }

    override fun onCleared() {
        streaming?.cancel()
        super.onCleared()
    }
}
