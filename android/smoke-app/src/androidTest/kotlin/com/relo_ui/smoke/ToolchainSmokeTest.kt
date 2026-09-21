package com.relo_ui.smoke

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import org.junit.Rule
import org.junit.Test

class ToolchainSmokeTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test fun inputAndActivityRecreationWork() {
        compose.onNodeWithText("Development environment ready").assertIsDisplayed()
        compose.onNodeWithText("Increment").performClick()
        compose.onNodeWithText("Count: 1").assertIsDisplayed()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Count: 1").assertIsDisplayed()
    }
}
