package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import androidx.activity.BackEventCompat
import androidx.activity.OnBackPressedDispatcher
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/** Host-rendered gesture and palette checks. Device frame timing needs an Android GPU. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w390dp-h844dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class PredictiveBackThemeTest {
    @get:Rule val compose = createComposeRule()

    private lateinit var rootView: View
    private lateinit var dispatcher: OnBackPressedDispatcher
    private var background = Color.Unspecified
    private var darkAppearance = false
    private val record = System.getenv("FFPP_CAPTURE_BACK_MOTION") == "1"

    private fun launch(dark: Boolean): MobileApp {
        val app = compose.runOnUiThread {
            val context = RuntimeEnvironment.getApplication()
            context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
            MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        }
        compose.waitUntil(15_000) {
            shadowOf(android.os.Looper.getMainLooper()).idle()
            app.loaded
        }
        compose.runOnUiThread {
            app.putSettings(mapOf(
                "autoCheckUpdate" to false,
                "language" to "zh",
                "colorMode" to if (dark) "dark" else "light",
                "themeStyle" to "glass",
                "predictiveBack" to true,
                "disableAnimations" to false,
                "backgroundImage" to "",
                "themeColor2" to -1L,
            ))
            app.go("settings")
            app.go("logs")
        }
        compose.setContent {
            rootView = LocalView.current
            dispatcher = checkNotNull(LocalOnBackPressedDispatcherOwner.current).onBackPressedDispatcher
            MobileTheme(app) {
                val page = MaterialTheme.colorScheme.background
                val night = LocalDarkAppearance.current
                SideEffect { background = page; darkAppearance = night }
                Workspace(app, hardwareAccelerated = false)
            }
        }
        compose.onNodeWithText("日志").assertIsDisplayed()
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        return app
    }

    private fun headerBounds(): Rect = compose.onNodeWithText("日志").fetchSemanticsNode().boundsInRoot

    private fun assertPalette(dark: Boolean, expected: Color) {
        compose.runOnIdle {
            assertEquals("The requested theme must survive gesture frames", dark, darkAppearance)
            assertEquals("The page palette must stay stable throughout the gesture", expected, background)
            assertTrue(if (dark) background.luminance() < .1f else background.luminance() > .9f)
        }
    }

    private fun capture(folder: String, frame: Int, dark: Boolean) {
        if (!record) return
        val output = File("build/reports/ui/predictive-back/$folder", frame.toString().padStart(3, '0') + ".png")
        checkNotNull(output.parentFile).mkdirs()
        val bitmap = compose.runOnIdle {
            Bitmap.createBitmap(rootView.width, rootView.height, Bitmap.Config.ARGB_8888).also {
                rootView.draw(Canvas(it))
            }
        }
        // The uncovered edge exposes the workspace background during the gesture.
        val corner = Color(bitmap.getPixel(0, 0))
        assertTrue("The uncovered workspace edge must follow the requested theme", if (dark) corner.luminance() < .1f else corner.luminance() > .9f)
        output.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
    }

    private fun event(edge: Int, progress: Float) = BackEventCompat(
        if (edge == BackEventCompat.EDGE_RIGHT) rootView.width.toFloat() else 0f,
        rootView.height * .5f, progress, edge,
    )

    private fun exercise(dark: Boolean, edge: Int) {
        val app = launch(dark)
        val palette = background
        val mode = if (dark) "dark" else "light"
        val side = if (edge == BackEventCompat.EDGE_RIGHT) "right" else "left"
        val initial = headerBounds()
        val cancelFolder = "$mode-$side-cancel"
        var frame = 0
        capture(cancelFolder, frame++, dark)
        compose.runOnIdle { dispatcher.dispatchOnBackStarted(event(edge, 0f)) }
        for (step in 1..12) {
            compose.runOnIdle { dispatcher.dispatchOnBackProgressed(event(edge, step * .06f)) }
            compose.mainClock.advanceTimeBy(16)
            compose.waitForIdle()
            assertPalette(dark, palette)
            compose.runOnIdle { assertEquals("A gesture preview must retain the route", "logs", app.route) }
            capture(cancelFolder, frame++, dark)
        }
        val held = headerBounds()
        assertTrue("The outgoing page must scale during prediction", held.width < initial.width - .5f)
        assertTrue("Movement must follow the physical gesture edge",
            if (edge == BackEventCompat.EDGE_RIGHT) held.center.x < initial.center.x else held.center.x > initial.center.x)
        compose.runOnIdle { dispatcher.dispatchOnBackCancelled() }
        for (step in 1..20) {
            compose.mainClock.advanceTimeBy(16)
            compose.waitForIdle()
            assertPalette(dark, palette)
            compose.runOnIdle { assertEquals("Cancelling must preserve the route", "logs", app.route) }
            if (step == 4) {
                val returning = headerBounds()
                assertTrue("Cancellation must move smoothly back from the gesture position", returning.width > held.width + .1f)
                assertTrue("Cancellation must retain intermediate animation frames", returning.width < initial.width - .1f)
            }
            capture(cancelFolder, frame++, dark)
        }
        val restored = headerBounds()
        assertEquals(initial.left, restored.left, .5f)
        assertEquals(initial.top, restored.top, .5f)
        assertEquals(initial.width, restored.width, .5f)
        assertEquals(initial.height, restored.height, .5f)

        val commitFolder = "$mode-$side-complete"
        frame = 0
        capture(commitFolder, frame++, dark)
        compose.runOnIdle { dispatcher.dispatchOnBackStarted(event(edge, 0f)) }
        for (step in 1..12) {
            compose.runOnIdle { dispatcher.dispatchOnBackProgressed(event(edge, step * .06f)) }
            compose.mainClock.advanceTimeBy(16)
            compose.waitForIdle()
            assertPalette(dark, palette)
            capture(commitFolder, frame++, dark)
        }
        compose.runOnIdle { dispatcher.onBackPressed() }
        for (step in 1..20) {
            compose.mainClock.advanceTimeBy(16)
            compose.waitForIdle()
            assertPalette(dark, palette)
            capture(commitFolder, frame++, dark)
        }
        compose.runOnIdle { assertEquals("Completing must reveal the preceding page", "settings", app.route) }
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        // A second completed gesture proves that the preceding transition left no stale state.
        compose.runOnIdle { dispatcher.dispatchOnBackStarted(event(edge, 0f)) }
        compose.runOnIdle { dispatcher.dispatchOnBackProgressed(event(edge, .5f)) }
        compose.mainClock.advanceTimeBy(16)
        compose.waitForIdle()
        compose.runOnIdle { dispatcher.onBackPressed() }
        compose.mainClock.advanceTimeBy(400)
        compose.waitForIdle()
        compose.runOnIdle { assertEquals("project", app.route) }
        compose.onNodeWithContentDescription("项目").assertIsSelected()
        assertPalette(dark, palette)
        compose.mainClock.autoAdvance = true
    }

    @Test fun lightThemeLeftEdgeReturnsAndCancelsSmoothly() = exercise(false, BackEventCompat.EDGE_LEFT)
    @Test fun lightThemeRightEdgeReturnsAndCancelsSmoothly() = exercise(false, BackEventCompat.EDGE_RIGHT)
    @Test fun darkThemeLeftEdgeReturnsAndCancelsSmoothly() = exercise(true, BackEventCompat.EDGE_LEFT)
    @Test fun darkThemeRightEdgeReturnsAndCancelsSmoothly() = exercise(true, BackEventCompat.EDGE_RIGHT)
}
