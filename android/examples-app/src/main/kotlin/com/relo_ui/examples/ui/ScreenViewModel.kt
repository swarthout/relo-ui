package com.relo_ui.examples.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.relo_ui.ReloUI
import com.relo_ui.core.RemoteDocument
import com.relo_ui.core.RemoteNavigation
import com.relo_ui.core.RemoteSession
import com.relo_ui.examples.data.DemoRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement

sealed interface ScreenState {
    data object Loading : ScreenState

    data class Ready(val session: RemoteSession) : ScreenState

    data class Failed(val message: String) : ScreenState
}

sealed interface ScreenEvent {
    data class Navigate(val route: String, val payload: JsonElement, val present: Boolean) :
        ScreenEvent

    data class Message(val text: String) : ScreenEvent

    data object Dismiss : ScreenEvent
}

/** A session survives its Fragment's view recreation and closes when the screen is popped. */
abstract class ScreenViewModel(
    private val documentId: String,
    protected val repository: DemoRepository,
    routes: Set<String> = emptySet(),
) : ViewModel() {
    protected val runtime = ReloUI().also { com.relo_ui.components.ReloUIComponents.install(it) }
    private val mutableState = MutableStateFlow<ScreenState>(ScreenState.Loading)
    val state = mutableState.asStateFlow()
    private val eventChannel = Channel<ScreenEvent>(Channel.BUFFERED)
    val events = eventChannel.receiveAsFlow()
    private var loading: Job? = null
    var session: RemoteSession? = null
        private set

    init {
        runtime.navigation =
            object : RemoteNavigation {
                override fun supports(route: String) = route in routes

                override suspend fun navigate(
                    route: String,
                    payload: JsonElement,
                    present: Boolean,
                ) {
                    eventChannel.send(ScreenEvent.Navigate(route, payload, present))
                }

                override suspend fun dismiss() {
                    eventChannel.send(ScreenEvent.Dismiss)
                }
            }
    }

    protected open suspend fun prepare() = Unit

    protected open fun onSessionReady(session: RemoteSession) = Unit

    protected open fun onOutput(name: String, payload: JsonElement) = Unit

    protected fun showMessage(text: String) {
        eventChannel.trySend(ScreenEvent.Message(text))
    }

    fun load() {
        if (session != null || loading?.isActive == true) return
        loading =
            viewModelScope.launch {
                mutableState.value = ScreenState.Loading
                try {
                    prepare()
                    val envelope = repository.get("/ui/$documentId")
                    val document =
                        withContext(Dispatchers.Default) {
                            RemoteDocument.decode(envelope.toString())
                        }
                    val loadedSession = runtime.session(document)
                    loadedSession.onError = { showMessage(it.message) }
                    loadedSession.onEvent = ::onOutput
                    session = loadedSession
                    onSessionReady(loadedSession)
                    mutableState.value = ScreenState.Ready(loadedSession)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    session?.close()
                    session = null
                    mutableState.value =
                        ScreenState.Failed(error.message ?: "Unable to load screen")
                }
            }
    }

    override fun onCleared() {
        loading?.cancel()
        session?.close()
        session = null
        eventChannel.close()
    }
}
