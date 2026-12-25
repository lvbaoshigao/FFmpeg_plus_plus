package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.junit4.createComposeRule
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [31, 35], application = Application::class, qualifiers = "w390dp-h844dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class GlassBackdropTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var rootView: View

    @Test fun dialogsCannotSampleTheParentWindow() {
        var hostHasSource = false
        var dialogHasSource = true
        compose.setContent {
            val source = GlassSource(rememberLayerBackdrop(), LocalView.current, backdropCapabilities(31, true))
            CompositionLocalProvider(LocalGlassBackdrop provides source) {
                hostHasSource = currentGlassSource() === source
                Dialog(onDismissRequest = {}) {
                    dialogHasSource = currentGlassSource() != null
                    Box(Modifier.fillMaxSize())
                }
            }
        }
        compose.runOnIdle { assertTrue(hostHasSource && !dialogHasSource) }
    }

    @Test fun recordedBackdropContainsBackgroundButNotForeground() {
        compose.setContent {
            rootView = LocalView.current
            val backdrop = rememberLayerBackdrop()
            Box(Modifier.fillMaxSize()) {
                WorkspaceScene(backdrop, background = {
                    Box(Modifier.fillMaxSize().background(Color(0xFF145A32)))
                }) {
                    // A foreground marker must never become part of the source layer.
                    Box(Modifier.fillMaxSize().background(Color(0xFFE91155)))
                }
                Box(Modifier.fillMaxSize().drawBackdrop(
                    backdrop = backdrop,
                    shape = { RectangleShape },
                    effects = {},
                    highlight = { null },
                    shadow = { null },
                ))
            }
        }
        compose.waitForIdle()
        val image = compose.runOnIdle {
            Bitmap.createBitmap(rootView.width, rootView.height, Bitmap.Config.ARGB_8888).also {
                rootView.draw(Canvas(it))
            }
        }
        val center = image.getPixel(image.width / 2, image.height / 2)
        assertTrue("Only the green background may be captured, not the pink foreground: "+
            Integer.toHexString(center), android.graphics.Color.green(center) > android.graphics.Color.red(center))
    }

    @Test fun glassConsumerSamplesBackgroundWithoutRecordingItself() {
        compose.setContent {
            rootView = LocalView.current
            val backdrop = rememberLayerBackdrop()
            WorkspaceScene(backdrop, background = {
                Box(Modifier.fillMaxSize().background(Color(0xFF145A32)))
            }) {
                Box(Modifier.fillMaxSize().drawBackdrop(
                    backdrop = backdrop,
                    shape = { RectangleShape },
                    effects = {},
                    highlight = { null },
                    shadow = { null },
                    onDrawSurface = { drawRect(Color.White.copy(alpha = .20f)) },
                ))
            }
        }

        compose.waitForIdle()
        val image = compose.runOnIdle {
            Bitmap.createBitmap(rootView.width, rootView.height, Bitmap.Config.ARGB_8888).also {
                rootView.draw(Canvas(it))
            }
        }
        assertTrue("The sampled glass scene should render visible pixels", image.width > 0 && image.height > 0)
        val center = image.getPixel(image.width / 2, image.height / 2)
        assertTrue("Glass should retain the colored background under its surface",
            android.graphics.Color.green(center) > android.graphics.Color.red(center))
    }
}
