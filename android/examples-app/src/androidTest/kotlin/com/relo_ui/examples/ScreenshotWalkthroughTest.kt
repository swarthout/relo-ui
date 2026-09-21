package com.relo_ui.examples

import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import androidx.recyclerview.widget.RecyclerView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Captures real emulator frames only after asserting the demonstrated state. */
@RunWith(AndroidJUnit4::class)
class ScreenshotWalkthroughTest {
    private lateinit var currentActivity: MainActivity
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun text(value: String) = visibleText(device, value)

    private fun capture(name: String) {
        val deadline = SystemClock.uptimeMillis() + 5000
        var ready = false
        while (!ready && SystemClock.uptimeMillis() < deadline) {
            InstrumentationRegistry.getInstrumentation().runOnMainSync {
                fun loaded(view: View): Boolean {
                    if (
                        view.javaClass.simpleName == "RemoteImageView" &&
                            view.isShown &&
                            view.getGlobalVisibleRect(android.graphics.Rect())
                    ) {
                        return (view as android.widget.ImageView).drawable != null
                    }
                    return view !is ViewGroup ||
                        (0 until view.childCount).all { loaded(view.getChildAt(it)) }
                }
                ready =
                    androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry.getInstance()
                        .getActivitiesInStage(androidx.test.runner.lifecycle.Stage.RESUMED)
                        .all { loaded(it.window.decorView) }
            }
            if (!ready) SystemClock.sleep(25)
        }
        assertTrue("Visible image did not load before capture: $name", ready)
        SystemClock.sleep(500)
        device.executeShellCommand("screencap -p /sdcard/Download/relo-screenshots/$name.png")
    }

    private fun hide(s: ActivityScenario<MainActivity>) {
        s.onActivity {
            (it.getSystemService(android.content.Context.INPUT_METHOD_SERVICE)
                    as android.view.inputmethod.InputMethodManager)
                .hideSoftInputFromWindow(it.window.decorView.windowToken, 0)
        }
    }

    private fun open(s: ActivityScenario<MainActivity>, id: String, label: String) {
        s.onActivity { it.openExample(id) }
        awaitLoadedScreen(s, id)
        s.onActivity { currentActivity = it }
        text(label)
    }

    private fun bottom() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            fun visit(v: View) {
                if (v is RecyclerView) v.scrollToPosition((v.adapter?.itemCount ?: 1) - 1)
                else if (v is ViewGroup) for (i in 0 until v.childCount) visit(v.getChildAt(i))
            }
            visit(currentActivity.window.decorView)
        }
    }

    private fun responding(): Boolean {
        var value = false
        // ActivityScenario.onActivity waits for UI idle before dispatch. An animated
        // ProgressBar on API 24 can keep it waiting until the whole stream is done.
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            value =
                (currentActivity.supportFragmentManager.findFragmentById(R.id.screen_container)
                        as com.relo_ui.examples.screens.chat.ChatFragment)
                    .screenModel
                    .session!!
                    .data
                    .getValue("responding")
                    .jsonPrimitive
                    .boolean
        }
        return value
    }

    @Test
    fun captureWalkthrough() {
        device.executeShellCommand("mkdir -p /sdcard/Download/relo-screenshots")
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            text("Account settings")
            capture("01-gallery")
            UiScrollable(UiSelector().scrollable(true))
                .scrollIntoView(UiSelector().text("Shared hotel details"))
            text("Shared hotel details")
            capture("02-gallery-more")
            open(s, "settings", "Save")
            capture("03-settings-initial")
            device.findObject(By.clazz(EditText::class.java)).text = "Android tester"
            hide(s)
            capture("04-settings-edited")
            s.recreate()
            text("Save")
            assertEquals("Android tester", device.findObject(By.clazz(EditText::class.java)).text)
            capture("05-settings-retained-after-recreation")
            text("Save").click()
            device.waitForIdle()
            capture("06-settings-saved")
            SystemClock.sleep(3500)
            device.findObject(By.clazz(EditText::class.java)).text = "   "
            hide(s)
            text("Save").click()
            text("Display name cannot be empty")
            capture("06b-settings-validation-error")
            text("Privacy").click()
            text("Done")
            capture("07-privacy-dialog")
            text("Done").click()
            open(s, "map", "Recenter")
            capture("08-map-initial")
            device.swipe(
                device.displayWidth / 3,
                device.displayHeight / 2,
                device.displayWidth * 2 / 3,
                device.displayHeight * 3 / 5,
                20,
            )
            capture("09-map-panned")
            text("Recenter").click()
            capture("10-map-recentered")
            open(s, "social-feed", "Maya Chen")
            capture("11-feed-initial")
            device.findObjects(By.text("Show / hide details")).first().click()
            text("The trail starts just past the lighthouse. Bring a jacket!")
            capture("12-feed-expanded")
            text("Like · 24").click()
            text("Unlike · 25")
            capture("13-feed-liked")
            open(s, "ecommerce", "Everyday mug")
            capture("14-product-initial")
            text("Ocean").click()
            text("Selected: Ocean")
            capture("15-product-selected")
            text("Add to cart").click()
            text("Added 1 Ocean mugs to your cart.")
            capture("16-product-added")
            text("View cart").click()
            text("Demo cart")
            capture("17-cart-dialog")
            text("Done").click()
            open(s, "travel-hotels", "Find your stay")
            capture("18-hotels-results")
            device.findObject(By.clazz(EditText::class.java)).text = "Nowhere"
            hide(s)
            text("Search hotels").click()
            text("No stays found. Try another destination or filter.")
            capture("19-hotels-empty")
            open(s, "shared-explore", "Your next trip")
            capture("20-shared-explore")
            text("Save hotel").click()
            text("Saved")
            capture("20b-shared-favorite-saved")
            visibleText(device, "View rooms").click()
            text("Recenter")
            capture("21-shared-hotel-details")
            open(s, "ai-chat", "Travel assistant")
            capture("22-chat-initial")
            bottom()
            capture("23-chat-structured-cards")
            device.findObject(By.clazz(EditText::class.java)).text = "Show more hotels"
            hide(s)
            capture("24-chat-draft")
            clickNativeButton(s, "Send")
            val deadline = SystemClock.uptimeMillis() + 10000
            while (!responding() && SystemClock.uptimeMillis() < deadline) SystemClock.sleep(50)
            assertTrue(responding())
            bottom()
            capture("25-chat-streaming")
            while (responding() && SystemClock.uptimeMillis() < deadline + 15000) SystemClock.sleep(
                100
            )
            assertFalse(responding())
            bottom()
            assertEquals("", device.findObject(By.clazz(EditText::class.java)).text.orEmpty())
            capture("26-chat-completed")
        }
    }
}
