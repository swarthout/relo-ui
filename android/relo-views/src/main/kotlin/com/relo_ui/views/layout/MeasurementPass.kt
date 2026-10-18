package com.relo_ui.views.layout

/** A native traversal can propose several sizes to the same nested flex tree. */
internal object MeasurementPass {
    private class State(var depth: Int = 0, var token: Any = Any())
    private val states = object : ThreadLocal<State>() {
        override fun initialValue() = State()
    }

    fun run(measure: (Any) -> Unit) {
        val state = states.get()
        if (state.depth++ == 0) state.token = Any()
        try {
            measure(state.token)
        } finally {
            state.depth--
        }
    }
}
