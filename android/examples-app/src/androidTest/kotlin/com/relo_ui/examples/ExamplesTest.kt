package com.relo_ui.examples

import android.os.SystemClock
import android.widget.EditText
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.*
import com.relo_ui.examples.ui.ReloScreenFragment
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ExamplesTest {
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun text(value: String) = visibleText(device, value)

    private fun hideKeyboard(s: ActivityScenario<MainActivity>) {
        s.onActivity { a ->
            (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE)
                    as android.view.inputmethod.InputMethodManager)
                .hideSoftInputFromWindow(a.window.decorView.windowToken, 0)
        }
    }

    private fun open(s: ActivityScenario<MainActivity>, id: String, expected: String) {
        s.onActivity { it.openExample(id) }
        awaitLoadedScreen(s, id)
        text(expected)
    }

    @Test
    fun allEightExamplesRenderFromPython() {
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            text("Account settings")
            for ((id, label) in
                listOf(
                    "settings" to "Save",
                    "map" to "Recenter",
                    "social-feed" to "Maya Chen",
                    "ecommerce" to "Everyday mug",
                    "travel-hotels" to "Find your stay",
                    "ai-chat" to "Travel assistant",
                    "shared-explore" to "Your next trip",
                    "shared-hotel-details" to "Recenter",
                )) {
                open(s, id, label)
                assertFalse(device.hasObject(By.textContains("Unable to open example")))
            }
        }
    }

    @Test
    fun settingsDraftSurvivesRotationAndSave() {
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            open(s, "settings", "Save")
            val field = device.findObject(By.clazz(EditText::class.java))
            field.text = "  Android tester  "
            hideKeyboard(s)
            s.recreate()
            text("Save")
            assertEquals(
                "  Android tester  ",
                device.wait(Until.findObject(By.clazz(EditText::class.java)), 5000).text,
            )
            text("Save").click()
            text("Android tester")
            text("Privacy").click()
            text("Done").click()
            assertEquals(
                "Android tester",
                device.wait(Until.findObject(By.clazz(EditText::class.java)), 5000).text,
            )
        }
    }

    @Test
    fun feedExpansionAndLike() {
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            open(s, "social-feed", "Maya Chen")
            device.findObjects(By.text("Show / hide details")).first().click()
            text("The trail starts just past the lighthouse. Bring a jacket!")
            text("Like · 24").click()
            text("Unlike · 25")
            s.onActivity { it.showGallery() }
            text("Account settings")
            open(s, "social-feed", "Unlike · 25")
        }
    }

    @Test
    fun hotelSearchShowsEmptyState() {
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            open(s, "travel-hotels", "Find your stay")
            device.findObject(By.clazz(EditText::class.java)).text = "Nowhere"
            hideKeyboard(s)
            text("Search hotels").click()
            text("No stays found. Try another destination or filter.")
        }
    }

    @Test
    fun mapCommandAndSharedNavigation() {
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            open(s, "map", "Recenter")
            device.swipe(
                device.displayWidth / 3,
                device.displayHeight / 2,
                device.displayWidth * 2 / 3,
                device.displayHeight * 3 / 5,
                20,
            )
            text("Recenter").click()
            assertTrue(device.wait(Until.hasObject(By.descContains("Demo map")), 5000))
            open(s, "shared-explore", "Your next trip")
            visibleText(device, "View rooms").click()
            awaitLoadedScreen(s, "shared-hotel-details")
            text("Recenter")
        }
    }

    @Test
    fun simulatedChatAcceptsInput() {
        ActivityScenario.launch(MainActivity::class.java).use { s ->
            open(s, "ai-chat", "Travel assistant")
            device.findObject(By.clazz(EditText::class.java)).text = "Show more hotels"
            hideKeyboard(s)
            text("Send").click()
            var accepted = false
            val deadline = SystemClock.uptimeMillis() + 10_000
            while (!accepted && SystemClock.uptimeMillis() < deadline) {
                s.onActivity { activity ->
                    val screen =
                        activity.supportFragmentManager.findFragmentById(R.id.screen_container)
                            as ReloScreenFragment
                    val messages = screen.screenModel.session!!.data.getValue("messages").jsonArray
                    accepted =
                        messages.any { message ->
                            val item = message.jsonObject
                            item["roleLabel"] == JsonPrimitive("You") &&
                                item.getValue("blocks").jsonArray.any { block ->
                                    block.jsonObject["text"] == JsonPrimitive("Show more hotels")
                                }
                        }
                }
                if (!accepted) SystemClock.sleep(50)
            }
            assertTrue("Backend must accept the literal user message", accepted)
            device.waitForIdle()
            assertTrue(device.findObject(By.clazz(EditText::class.java)).text.isNullOrEmpty())
        }
    }
}
