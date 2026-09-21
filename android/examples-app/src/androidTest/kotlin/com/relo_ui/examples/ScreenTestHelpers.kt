package com.relo_ui.examples

import android.os.SystemClock
import androidx.test.core.app.ActivityScenario
import com.relo_ui.examples.ui.ReloScreenFragment
import com.relo_ui.examples.ui.ScreenState

/** Wait for backend loading, not a toolbar title that may be visible immediately. */
fun awaitLoadedScreen(scenario: ActivityScenario<MainActivity>, id: String) {
    val deadline = SystemClock.uptimeMillis() + 15_000
    while (SystemClock.uptimeMillis() < deadline) {
        var ready = false
        scenario.onActivity { activity ->
            val screen = activity.supportFragmentManager.findFragmentById(R.id.screen_container)
            if (screen is ReloScreenFragment && screen.tag == id) {
                when (val state = screen.screenModel.state.value) {
                    is ScreenState.Ready -> ready = true
                    is ScreenState.Failed -> throw AssertionError(state.message)
                    ScreenState.Loading -> Unit
                }
            }
        }
        if (ready) return
        SystemClock.sleep(50)
    }
    throw AssertionError("Screen did not load: $id")
}

/** UiAutomator waits for accessibility idle on older Android, which can outlast a short stream. */
fun clickNativeButton(scenario: ActivityScenario<MainActivity>, title: String) {
    scenario.onActivity { activity ->
        val pending = ArrayDeque<android.view.View>()
        pending.add(activity.window.decorView)
        var clicked = false
        while (pending.isNotEmpty()) {
            val view = pending.removeFirst()
            if (view is android.widget.Button && view.text.toString() == title) {
                check(view.isEnabled) { "Button is disabled: $title" }
                check(view.performClick()) { "Button did not handle click: $title" }
                clicked = true
                break
            }
            if (view is android.view.ViewGroup) {
                for (index in 0 until view.childCount) pending.add(view.getChildAt(index))
            }
        }
        check(clicked) { "Button not found: $title" }
    }
}

/** Bring real controls into view when a screen is taller than the device. */
fun visibleText(
    device: androidx.test.uiautomator.UiDevice,
    value: String,
): androidx.test.uiautomator.UiObject2 {
    val pattern =
        java.util.regex.Pattern.compile(
            java.util.regex.Pattern.quote(value),
            java.util.regex.Pattern.CASE_INSENSITIVE,
        )
    val selector = androidx.test.uiautomator.By.text(pattern)
    device.wait(androidx.test.uiautomator.Until.findObject(selector), 1500)?.let {
        return it
    }
    val scroll =
        androidx.test.uiautomator.UiScrollable(
            androidx.test.uiautomator.UiSelector().scrollable(true)
        )
    if (scroll.exists())
        scroll.scrollIntoView(androidx.test.uiautomator.UiSelector().textMatches(pattern.pattern()))
    return device.wait(androidx.test.uiautomator.Until.findObject(selector), 10_000)
        ?: throw AssertionError("Text not found: $value")
}
