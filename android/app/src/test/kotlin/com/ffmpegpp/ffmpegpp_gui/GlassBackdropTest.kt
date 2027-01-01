package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import androidx.compose.foundation.background
import androidx.compose.foundation.Canvas as ComposeCanvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import org.junit.Assert.assertTrue
import org.junit.Assert.assertEquals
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

    @Test fun transformedGlassKeepsTheWallpaperAtItsScreenPosition() {
        val scale = mutableFloatStateOf(1f)
        val travel = mutableFloatStateOf(0f)
        val first = Color(0xFF145A32)
        val second = Color(0xFF2469B5)
        compose.setContent {
            rootView = LocalView.current
            val source = GlassSource(rememberLayerBackdrop(), rootView, backdropCapabilities(31, true))
            CompositionLocalProvider(LocalGlassLighting provides GlassLighting(highlight = 0f)) {
                Box(Modifier.fillMaxSize()) {
                    WorkspaceScene(source.layer, background = {
                        ComposeCanvas(Modifier.fillMaxSize()) {
                            val cell = 20.dp.toPx()
                            for (row in 0..(size.height / cell).toInt())
                                for (column in 0..(size.width / cell).toInt())
                                    drawRect(if ((row + column) % 2 == 0) first else second,
                                        Offset(column * cell, row * cell), Size(cell, cell))
                        }
                    }) {
                        Box(Modifier.fillMaxSize().background(Color.Magenta))
                    }
                    Box(Modifier.offset(70.dp, 130.dp).size(180.dp, 100.dp)
                        .sampleGlass(source, GlassEffect.Frosted, RectangleShape, Color.Transparent, 0.dp,
                            layerBlock = {
                                scaleX = scale.floatValue
                                scaleY = scale.floatValue
                                translationX = travel.floatValue.dp.toPx()
                                translationY = -travel.floatValue.dp.toPx()
                            }).testTag("aligned-glass"))
                }
            }
        }
        for ((zoom, shift) in listOf(1f to 0f, 1.3f to 17f, .82f to -11f)) {
            compose.runOnIdle { scale.floatValue = zoom; travel.floatValue = shift }
            compose.waitForIdle()
            val bounds = compose.onNodeWithTag("aligned-glass").fetchSemanticsNode().boundsInRoot
            val image = compose.runOnIdle {
                Bitmap.createBitmap(rootView.width, rootView.height, Bitmap.Config.ARGB_8888).also {
                    rootView.draw(Canvas(it))
                }
            }
            val cell = with(compose.density) { 20.dp.toPx() }
            var checked = 0
            // Compare cell centres away from antialiasing at the sampled edge.
            for (row in 0..(image.height / cell).toInt()) for (column in 0..(image.width / cell).toInt()) {
                val x = (column + .5f) * cell
                val y = (row + .5f) * cell
                if (x < bounds.left + cell || x >= bounds.right - cell ||
                    y < bounds.top + cell || y >= bounds.bottom - cell) continue
                val expected = if ((row + column) % 2 == 0) first else second
                checked++
                assertEquals("Wallpaper moved under glass at scale $zoom, translation $shift ($x,$y)",
                    expected.toArgb(), image.getPixel(x.toInt(), y.toInt()))
            }
            assertTrue("The transformed sample must contain multiple background cells", checked >= 6)
            image.recycle()
        }
    }
}
