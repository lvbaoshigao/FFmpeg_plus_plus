package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files
import java.util.concurrent.ConcurrentLinkedQueue

class NativeBackendTest {
    @get:Rule val tmp = TemporaryFolder()

    private class Loopback : Transport {
        val messages = ConcurrentLinkedQueue<ByteArray>()
        val stopped = CompletableDeferred<Unit>()
        val pending = CompletableDeferred<Unit>()
        override fun start() = 0
        override fun stop() { stopped.complete(Unit) }
        override fun poll() = messages.poll()
        override fun send(request: ByteArray): Int {
            val input = JSONObject(request.decodeToString())
            val id = input.getString("id")
            val action = input.getString("action")
            if (action == "hold") { pending.complete(Unit); return 0 }
            if (action == "overflow" || action == "rejected_overflow") {
                messages.add(JSONObject().put("type", "transport_error").toString().encodeToByteArray())
                return if (action == "overflow") 0 else -1
            }
            if (action == "transcode") messages.add(JSONObject().put("type", "progress").put("task_id", id)
                .put("progress", 42).toString().encodeToByteArray())
            val failure = action in listOf("fppx_import", "invalid")
            val result = JSONObject().put("id", id).put("success", !failure).put("data", input.getJSONObject("params"))
            if (failure) result.put("error", "rejected")
            messages.add(result.toString().encodeToByteArray())
            return if (action == "invalid") -1 else 0
        }
    }

    @Test fun legacyAppearanceMapsToTwoStylesAndKeepsExplicitSettings() {
        val glass = JSONObject().put("themePreset", "frosted").put("cardMaterial", "follow").put("glassBlur", 9)
            .put("mobileNavLiquidGlassEnabled", true).normalizeAppearance()
        assertEquals("glass", glass.getString("themeStyle"))
        assertEquals("liquidGlass", glass.getString("themePreset"))
        assertEquals("frosted", glass.getString("cardMaterial"))
        assertEquals(9, glass.getInt("glassBlur"))
        assertTrue(glass.getBoolean("mobileNavLiquidGlassEnabled"))
        val stable = glass.toString()
        assertEquals(stable, glass.normalizeAppearance().toString())
        val imported = importPreferences(JSONObject().put("theme_preset", "frosted").put("card_material", "solid"))
        assertEquals("solid", imported.getString("cardMaterial"))
        assertFalse(imported.getBoolean("mobileNavLiquidGlassEnabled"))
        val monet = JSONObject().put("themeStyle", "retired").put("themeColor", 42).normalizeAppearance()
        assertEquals("material", monet.getString("themeStyle"))
        assertEquals(42, monet.getInt("themeColor"))
        assertEquals(0, JSONObject().normalizeAppearance().length())
    }

    @Test fun matchesConcurrentRequestsAndProgressWithoutLosingUnicode() = runBlocking {
        val transport = Loopback()
        val backend = NativeBackend(this, tmp.root, tmp.root, {}) { transport }
        try {
            withTimeout(5000) {
                val events = ConcurrentLinkedQueue<String>()
                val replies = (1..10).map { index -> async {
                    val id = "音轨 🎵 $index"
                    val result = backend.request("transcode", JSONObject().put("title", id), id) { events.add(it.getString("task_id")) }
                    assertEquals(id, result.getJSONObject("data").getString("title"))
                    result.getString("id")
                } }.awaitAll()
                assertEquals(replies.toSet(), events.toSet())
                assertFalse(backend.request("fppx_import").getBoolean("success"))
                assertTrue(runCatching { backend.request("invalid", id = "retry") }.exceptionOrNull() is BackendException)
                assertTrue(backend.request("ping", id = "retry").getBoolean("success"))
            }
        } finally { backend.close() }
        assertTrue(transport.stopped.isCompleted)
    }

    @Test fun rejectsDuplicateAndFailsAllPendingWhenResponsesAreLost() = expectTransportFailure("overflow")

    @Test fun overflowWhileDrainingARejectedRequestReleasesOtherWaiters() = expectTransportFailure("rejected_overflow")

    private fun expectTransportFailure(action: String) = runBlocking {
        val transport = Loopback()
        val backend = NativeBackend(this, tmp.root, tmp.root, {}) { transport }
        withTimeout(5000) {
            val held = async { runCatching { backend.request("hold", id = "held") } }
            transport.pending.await()
            assertTrue(runCatching { backend.request("ping", id = "held") }.isFailure)
            assertTrue(runCatching { backend.request(action) }.isFailure)
            assertTrue(held.await().isFailure)
            assertFalse(backend.ready)
        }
    }

    @Test fun missingLibraryReportsARecoverableBackendError() = runBlocking {
        val backend = NativeBackend(this, tmp.root, tmp.root, {}) { throw UnsatisfiedLinkError("unsupported ABI") }
        val error = runCatching { backend.request("check_env") }.exceptionOrNull()
        assertTrue(error?.stackTraceToString(), error is java.io.IOException &&
            generateSequence<Throwable>(error) { it.cause }.last() is UnsatisfiedLinkError)
        assertFalse(backend.ready)
        assertEquals("unsupported ABI", backend.error)
    }

    @Test fun legacySettingsAndGraphRoundTrip() {
        val old = JSONObject().put("theme_preset", "retired").put("max_concurrent_tasks", 3)
            .put("ai_api_key", "removed").put("ai_profiles", JSONArray().put(JSONObject().put("api_key", "removed")))
        old.put("mcp_allow_fs", false).put("font_weight", 3)
        val prefs = importPreferences(old)
        assertFalse(prefs.getBoolean("mcpAllowFsAccess"))
        assertEquals(3, prefs.getInt("fontWeightIndex"))
        assertEquals(3, prefs.getInt("maxConcurrentTasks"))
        assertEquals("material", prefs.getString("themeStyle"))
        assertEquals("material", prefs.getString("themePreset"))
        assertFalse(prefs.toString().contains("removed"))
        val clip = MediaItem(uid(), "clip.mp4", "示例", "video", graph = JSONObject().put("future", true))
        assertTrue(MediaItem.fromJson(clip.toJson()).graph.getBoolean("future"))
        assertEquals("audio.wav", safeFileName("../audio.wav"))
        assertEquals("media", safeFileName(".."))
        assertTrue(safeFileName("长".repeat(200) + ".wav").endsWith(".wav"))
    }

    /** Opt in with -PnativeHostDir=... and the host CMake JNI target. */
    @Test fun realJniProbesAndTranscodesMedia() = runBlocking {
        assumeTrue(System.getProperty("ffmpegpp.host") == "true")
        val dir = tmp.root
        for (name in listOf("ffmpeg", "ffprobe")) {
            val binary = System.getenv("PATH").orEmpty().split(File.pathSeparator).map { File(it, name) }.first { it.canExecute() }
            Files.createSymbolicLink(File(dir, "lib$name.so").toPath(), binary.toPath())
        }
        val input = File(dir, "样片 🎞.mp4")
        val output = File(dir, "result.mp4")
        val code = ProcessBuilder("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=red:s=160x90:d=1",
            "-c:v", "libx264", input.path).inheritIO().start().waitFor()
        assertEquals(0, code)
        val backend = NativeBackend(this, dir, dir, {})
        try {
            withTimeout(30000) {
                val probe = backend.request("probe", JSONObject().put("filepath", input.path)).getJSONObject("data")
                assertEquals(160, probe.getInt("width"))
                assertTrue(backend.request("plugin_capabilities").getBoolean("success"))
                backend.request("transcode", JSONObject().put("input", input.path).put("output", output.path)
                    .put("options", JSONObject().put("video_codec", "h264").put("preset", "ultrafast")))
                assertTrue(output.length() > 0)
                assertEquals(90, backend.request("probe", JSONObject().put("filepath", output.path)).getJSONObject("data").getInt("height"))
            }
        } finally { backend.close() }
    }
}
