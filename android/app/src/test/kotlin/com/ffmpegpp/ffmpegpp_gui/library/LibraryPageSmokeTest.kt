package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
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
class LibraryPageSmokeTest {
    @get:Rule val compose = createComposeRule()

    @Test fun libraryPageInitializesAndShowsEmptyLibrary() {
        val app = createApp()
        compose.runOnUiThread { app.go("library") }
        compose.setContent { MobileTheme(app) { Workspace(app, hardwareAccelerated = true) } }

        val library = compose.runOnIdle { app.library }
        compose.waitUntil(15_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            !library.loading
        }
        compose.onNodeWithText("Presets").assertExists()
        compose.onNodeWithText("Build a graph or import an FPPX or JSON file.").assertExists()
        compose.onNodeWithText("New graph").assertExists()
    }

    private fun createApp(): MobileApp {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        File(context.filesDir, "ffmpegpp_gui").deleteRecursively()
        File(context.filesDir, "quick_configs").deleteRecursively()
        File(context.filesDir, "mobile_settings.json").writeText(
            """{"language":"en","noPreload":true,"autoCheckUpdate":false}"""
        )
        val app = MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        compose.waitUntil(15_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            app.loaded
        }
        return app
    }
}
