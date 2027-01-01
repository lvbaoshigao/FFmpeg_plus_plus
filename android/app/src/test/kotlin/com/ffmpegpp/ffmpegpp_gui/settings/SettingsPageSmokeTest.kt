package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w390dp-h844dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsPageSmokeTest {
    @get:Rule val compose = createComposeRule()

    @Test fun settingsPageOpensSearchAndSettingsDetails() {
        val app = createApp()
        compose.runOnUiThread {
            app.putSettings(mapOf("pluginsEnabled" to true, "disableAnimations" to true))
            app.go("settings")
        }
        compose.setContent { MobileTheme(app) { Workspace(app, hardwareAccelerated = true) } }

        compose.onNodeWithText("Settings").assertExists()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithContentDescription("Search settings").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("Language")
        compose.onNodeWithContentDescription("Close search").performClick()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithText("Theme and cards").assertExists()
        compose.onNodeWithText("Language").performClick()
        compose.onNodeWithText("Interface language").assertExists()
        compose.onNodeWithText("Plugin display language").assertDoesNotExist()
        compose.onNodeWithText("Icon packs").assertDoesNotExist()
    }

    @Test fun canvasSettingsCanBeFoundAndPersistIndependently() {
        val app = createApp()
        compose.runOnUiThread {
            app.putSettings(navigationPresetValues("material") + ("disableAnimations" to true))
            app.go("settings")
        }
        compose.setContent { MobileTheme(app) { Workspace(app, hardwareAccelerated = false) } }
        compose.onNodeWithContentDescription("Search settings").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("Grid style")
        compose.onNodeWithText("Node editor").performClick()
        val snap = compose.onNodeWithText("Snap to grid")
        val grid = compose.onNodeWithText("Grid style")
        snap.assertIsOn()
        grid.performClick()
        compose.onNode(hasText("Dots") and isSelected()).assertIsDisplayed()
        compose.onNodeWithText("Hidden").performClick()
        compose.runOnIdle { assertEquals("none", app.settings.getString("nodeGridStyle")) }
        snap.assertIsOn().performClick().assertIsOff()
        grid.performClick()
        compose.onNodeWithText("Lines").performClick()
        compose.onNodeWithText("Canvas background").performClick()
        compose.onNodeWithText("Gray").performClick()
        snap.assertIsOff()
        val file = File(app.context.filesDir, "mobile_settings.json")
        compose.waitUntil(5_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            val saved = JSONObject(file.readText())
            saved.nodeGridStyle() == "lines" && !saved.optBoolean("nodeSnap", true) && saved.optString("canvasBg") == "gray"
        }
    }

    private fun createApp(): MobileApp {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        File(context.filesDir, "mobile_settings.json").writeText(
            """{"language":"en","noPreload":true,"autoCheckUpdate":false}"""
        )
        val app = MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        compose.waitUntil(15_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            app.loaded
        }
        assertTrue(app.loaded)
        return app
    }
}
