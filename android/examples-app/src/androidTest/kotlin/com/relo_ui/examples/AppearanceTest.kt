package com.relo_ui.examples

import android.content.Intent
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import com.relo_ui.core.RemoteDocument
import com.relo_ui.views.RemoteTheme
import com.relo_ui.views.ViewRuntime
import org.junit.Assert.*
import org.junit.Test

/** Real native layout under configuration overrides; no global emulator settings are modified. */
class AppearanceTest {
    private val xml =
        """
        <Scroll class="fill"><Column class="p-5 gap-5 bg-background">
          <Text text="RELO / LAYOUT STUDY" class="font-caption font-semibold text-accent" />
          <Text text="Room to breathe." class="font-large-title" />
          <Text text="Native controls. Flexible layouts. A theme that feels at home."
                class="font-body text-muted-foreground" />
          <Column class="p-4 gap-4 bg-card rounded-xl border-border">
            <Row class="gap-3 items-center">
              <Column class="flex-1 gap-1">
                <Text text="Your next chapter" class="font-headline" />
                <Text text="A good place to start something new." class="font-callout text-muted-foreground" />
              </Column>
              <Text text="NEW" class="shrink-0 px-3 py-2 rounded-full bg-muted font-caption text-accent" />
            </Row>
            <Row class="flex-wrap gap-2">
              <Text text="Thoughtful details" class="px-3 py-2 rounded-full bg-muted font-caption" />
              <Text text="Made for you" class="px-3 py-2 rounded-full bg-muted font-caption" />
              <Text text="Always native" class="px-3 py-2 rounded-full bg-muted font-caption" />
            </Row>
            <TextField label="Display name" value="Alex Morgan" class="input-outlined" />
            <Button title="Continue" class="button-prominent" />
            <Button title="Explore the collection" class="button-bordered" />
          </Column>
          <Row class="gap-3">
            <Column class="flex-1 p-4 gap-2 rounded-xl bg-card border-border">
              <Text text="08" class="font-title text-accent" />
              <Text text="Live examples" class="font-caption text-muted-foreground" />
            </Column>
            <Column class="flex-1 p-4 gap-2 rounded-xl bg-card border-border">
              <Text text="100%" class="font-title text-accent" />
              <Text text="Native Views" class="font-caption text-muted-foreground" />
            </Column>
          </Row>
        </Column></Scroll>
    """
            .trimIndent()

    @Test
    fun darkThemeUsesPairedNativeColorsAndReadableControls() = verify(true, 1f, "27-theme-dark")

    @Test
    fun largerTextRetainsIntrinsicHeightAndWrapping() = verify(false, 1.5f, "28-theme-large-text")

    private fun verify(night: Boolean, fontScale: Float, screenshot: String) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val intent =
            Intent(instrumentation.targetContext, TestHostActivity::class.java)
                .putExtra("testNight", night)
                .putExtra("testFontScale", fontScale)
        ActivityScenario.launch<TestHostActivity>(intent).use { scenario ->
            lateinit var session: com.relo_ui.core.RemoteSession
            scenario.onActivity { activity ->
                session = ViewRuntime().session(RemoteDocument(xml))
                activity.remote.setBackgroundColor(
                    RemoteTheme().color(activity.remote.context, "background")
                )
                activity.remote.attach(session, activity)
            }
            instrumentation.waitForIdleSync()
            scenario.onActivity { activity ->
                fun all(view: View): List<View> =
                    listOf(view) +
                        if (view is ViewGroup)
                            (0 until view.childCount).flatMap { all(view.getChildAt(it)) }
                        else emptyList()
                val texts = all(activity.remote).filterIsInstance<TextView>()
                val title = texts.single { it.text.toString() == "Room to breathe." }
                assertEquals(fontScale, activity.remote.resources.configuration.fontScale, 0.01f)
                if (night) assertEquals(0xfffafafa.toInt(), title.currentTextColor)
                val action = texts.single { it.text.toString() == "Continue" }
                assertEquals(
                    RemoteTheme().color(activity.remote.context, "foreground"),
                    title.currentTextColor,
                )
                assertEquals(
                    RemoteTheme().color(activity.remote.context, "on-accent"),
                    action.currentTextColor,
                )
                assertTrue(action.height >= 48 * activity.resources.displayMetrics.density)
                for (text in texts.filter { it.text.isNotEmpty() }) {
                    val layout = text.layout ?: continue
                    assertTrue(
                        "Clipped text: ${text.text}",
                        text.height >=
                            layout.height + text.compoundPaddingTop + text.compoundPaddingBottom,
                    )
                }
            }
            val device = UiDevice.getInstance(instrumentation)
            assertTrue(
                device.wait(
                    androidx.test.uiautomator.Until.hasObject(
                        androidx.test.uiautomator.By.text("Room to breathe.")
                    ),
                    5000,
                )
            )
            device.waitForIdle(2000)
            // Older emulators can still be composing the Activity launch transition
            // after native layout is idle. Capture only the settled window.
            SystemClock.sleep(1200)
            device.executeShellCommand("mkdir -p /sdcard/Download/relo-screenshots")
            device.executeShellCommand(
                "screencap -p /sdcard/Download/relo-screenshots/$screenshot.png"
            )
            scenario.onActivity { session.close() }
        }
    }
}
