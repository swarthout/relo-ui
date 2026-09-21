package com.relo_ui.examples

import android.widget.EditText
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import com.relo_ui.core.RemoteSession
import com.relo_ui.examples.screens.settings.SettingsFragment
import com.relo_ui.examples.ui.ReloScreenFragment
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FragmentLifecycleTest {
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun awaitText(value: String) {
        visibleText(device, value)
    }

    @Test
    fun backStackRestoresDraftAndPoppingClosesOnlyRemovedSession() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            awaitText("Account settings")
            scenario.onActivity { it.openExample("settings") }
            awaitText("Save")
            lateinit var settingsSession: RemoteSession
            scenario.onActivity { activity ->
                val fragment =
                    activity.supportFragmentManager.findFragmentById(R.id.screen_container)
                assertTrue(fragment is SettingsFragment)
                settingsSession = (fragment as SettingsFragment).screenModel.session!!
            }
            device.findObject(By.clazz(EditText::class.java)).text = "Back stack draft"
            device.waitForIdle()
            scenario.onActivity { it.openExample("map") }
            awaitText("Recenter")
            lateinit var mapSession: RemoteSession
            scenario.onActivity { activity ->
                val fragment =
                    activity.supportFragmentManager.findFragmentById(R.id.screen_container)
                        as ReloScreenFragment
                mapSession = fragment.screenModel.session!!
                assertFalse(settingsSession.isClosed)
                activity.supportFragmentManager.popBackStackImmediate()
            }
            awaitText("Save")
            assertEquals("Back stack draft", device.findObject(By.clazz(EditText::class.java)).text)
            scenario.onActivity { activity ->
                val fragment =
                    activity.supportFragmentManager.findFragmentById(R.id.screen_container)
                        as SettingsFragment
                assertSame(settingsSession, fragment.screenModel.session)
                assertTrue(mapSession.isClosed)
            }
            scenario.recreate()
            awaitText("Save")
            scenario.onActivity { activity ->
                val fragment =
                    activity.supportFragmentManager.findFragmentById(R.id.screen_container)
                        as SettingsFragment
                assertSame(settingsSession, fragment.screenModel.session)
                activity.showGallery()
                assertTrue(settingsSession.isClosed)
            }
            awaitText("Account settings")
        }
    }

    @Test
    fun destinationArgumentsSurviveRecreation() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                activity.navigate(
                    com.relo_ui.examples.ui.ScreenEvent.Navigate(
                        "product",
                        kotlinx.serialization.json.buildJsonObject {
                            put("id", kotlinx.serialization.json.JsonPrimitive("bag-1"))
                        },
                        false,
                    )
                )
            }
            awaitText("Daypack")
            awaitText("Selected: Slate")
            scenario.recreate()
            awaitText("Daypack")
            scenario.onActivity { activity ->
                val fragment =
                    activity.supportFragmentManager.findFragmentById(R.id.screen_container)!!
                assertEquals("bag-1", fragment.requireArguments().getString("resourceId"))
            }
        }
    }

    @Test
    fun sharedFavoriteSurvivesReturningFromDetail() {
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { it.openExample("shared-explore") }
            awaitText("Your next trip")
            device.findObject(By.text("Save hotel")).click()
            awaitText("Saved")
            visibleText(device, "View rooms").click()
            awaitText("Recenter")
            awaitText("Saved")
            scenario.onActivity { it.supportFragmentManager.popBackStackImmediate() }
            awaitText("Your next trip")
            awaitText("Saved")
        }
    }
}
