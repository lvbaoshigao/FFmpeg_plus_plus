package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.text.TextUtils
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class EditorRenderCacheTest {
    @Test fun stableWiresReusePathsAndMovedEndpointsRemainHittable() {
        val wire = EditorWire("wire", Offset(0f, 40f), Offset(200f, 40f), false)
        val path = wire.path
        repeat(120) {
            assertSame(wire, wire.shifted(Offset.Zero, Offset.Zero))
            assertSame(path, wire.path)
        }
        assertTrue(wire.hit(Offset(100f, 40f), 2f))
        assertFalse(wire.hit(Offset(100f, 100f), 2f))
        val moved = wire.shifted(Offset(30f, 60f), Offset(30f, 60f))
        assertNotSame(wire, moved)
        assertNotSame(path, moved.path)
        assertTrue(moved.hit(Offset(130f, 100f), 2f))
        assertEquals(Offset.Zero.copy(y = 40f), wire.start)
    }

    @Test fun cullingKeepsCurvesThatReturnIntoTheViewport() {
        // Both endpoints are left of the viewport. The first control point bends right.
        val wire = EditorWire("return", Offset(-10f, 0f), Offset(-20f, 200f), true)
        val viewport = Rect(0f, 0f, 300f, 300f)
        assertTrue(wire.bounds.overlaps(viewport))
        assertTrue(wire.hit(Offset(0.3125f, 31.25f), 2f))
        assertFalse(wire.bounds.overlaps(Rect(400f, 0f, 700f, 300f)))
        // Horizontal curves have zero-height bounds and must still be considered.
        assertTrue(EditorWire("horizontal", Offset(-40f, 30f), Offset(400f, 30f), false)
            .bounds.overlaps(viewport))
    }

    @Test fun textFittingTracksFontSizeWidthWeightAndContent() {
        val cache = EditorTextCache(4)
        val title = "高质量音频处理节点 · High quality audio processing"
        fun checkFit(text: String, width: Float, size: Float, bold: Boolean): String {
            val fitted = cache.fit(text, width, size, bold)
            assertEquals(TextUtils.ellipsize(text, cache.paint, width, TextUtils.TruncateAt.END).toString(), fitted)
            assertTrue(cache.paint.measureText(fitted) <= width + .01f)
            assertEquals(size, cache.paint.textSize, 0f)
            assertEquals(bold, cache.paint.typeface.isBold)
            return fitted
        }
        val fitted = checkFit(title, 120f, 17f, true)
        repeat(120) { assertSame(fitted, checkFit(title, 120f, 17f, true)) }
        checkFit(title, 200f, 17f, true)
        checkFit(title, 120f, 24f, true)
        checkFit(title, 120f, 17f, false)
        checkFit("替换后的节点名称", 120f, 17f, true)
        checkFit(title, 120f, 17f, true)
    }

    @Test fun sceneSizedCacheRetainsTitlesAcrossLargeGraphFrames() {
        val cache = EditorTextCache(600)
        val titles = List(300) { "Node $it with a long descriptive processing title" }
        val fitted = titles.map { cache.fit(it, 120f, 17f, true) }
        repeat(3) {
            titles.forEachIndexed { index, title ->
                assertSame("Visible titles must survive until the next frame", fitted[index],
                    cache.fit(title, 120f, 17f, true))
                cache.fit("Common output", 120f, 13f, false)
            }
        }
    }
}
