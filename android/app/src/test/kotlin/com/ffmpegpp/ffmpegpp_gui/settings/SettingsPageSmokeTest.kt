package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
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
        compose.runOnUiThread { app.go("settings") }
        compose.setContent { MobileTheme(app) { Workspace(app, hardwareAccelerated = true) } }

        compose.onNodeWithText("Settings").assertExists()
        compose.onNodeWithText("Search settings").assertExists()
        compose.onNodeWithText("Language").performClick()
        compose.onNodeWithText("Interface language").assertExists()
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
