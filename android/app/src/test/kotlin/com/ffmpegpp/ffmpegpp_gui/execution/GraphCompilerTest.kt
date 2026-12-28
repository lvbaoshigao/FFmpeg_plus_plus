package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.async
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.time.LocalDateTime
import java.util.Locale

class GraphCompilerTest {
    @get:Rule val temp = TemporaryFolder()
    private val staged get() = File(temp.root, "out/queued.mp4")
    private val work get() = File(temp.root, "work")
    private fun node(id: String, type: String, p: JSONObject = JSONObject()) =
        mediaJson("id" to id, "type" to type, "params" to p)
    private fun edge(from: String, to: String, kind: String = "data") =
        mediaJson("id" to "$from-$to-$kind", "from" to from, "to" to to, "kind" to kind)
    private fun block(id: String, type: String, ids: List<String>, p: JSONObject) =
        mediaJson("id" to id, "type" to type, "childNodeIds" to JSONArray(ids), "params" to p)
    private fun chain(vararg steps: JSONObject, sink: JSONObject = JSONObject(), blocks: List<JSONObject> = emptyList()): JSONObject {
        val nodes = listOf(node("start", "start"), *steps, node("end", "output", sink))
        return mediaJson("nodes" to JSONArray(nodes), "connections" to JSONArray(nodes.zipWithNext { a, b ->
            edge(a.getString("id"), b.getString("id"))
        }), "logicBlocks" to JSONArray(blocks))
    }
    private fun item(graph: JSONObject, kind: String = "video", mode: String = "merged"): MediaItem {
        val ext = when (kind) { "audio" -> "mp3"; "image" -> "png"; else -> "mp4" }
        return MediaItem("m", "/in/Folder/film.$ext", "film.$ext", kind, graph = graph, mode = mode)
    }
    private fun compile(graph: JSONObject, kind: String = "video", mode: String = "merged") =
        compileGraph(item(graph, kind, mode), staged, work)
    private fun MediaCall.path() = params.getString("output")
    private fun MediaCall.input() = params.getString("input")
    private fun MediaCall.options() = params.getJSONObject("options")
    private fun MediaCall.audio() = options().getJSONArray("af_filters").getString(0)

    @Test fun pausedFileCopyWaitsForResumeAndCanBeCancelled() = kotlinx.coroutines.runBlocking {
        val source = temp.newFile("input.mp4").apply { writeBytes(ByteArray(1024) { it.toByte() }) }
        suspend fun exercise(cancel: Boolean) {
            val target = File(temp.root, if (cancel) "cancelled.mp4" else "copy.mp4")
            val call = localCall(mediaJson("input" to source.path, "output" to target.path), "copy", JSONObject(), "mp4")
            val taskId = source.path
            val paused = kotlinx.coroutines.CompletableDeferred<Unit>()
            val finished = java.util.concurrent.CountDownLatch(1)
            val result = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.IO).async {
                try {
                    executeMediaTools(source, source, call, taskId) { event ->
                        if (event.optDouble("progress") == 0.0) {
                            check(controlLocalMedia(taskId, "pause"))
                            paused.complete(Unit)
                        }
                    }
                } finally { finished.countDown() }
            }
            try {
                kotlinx.coroutines.withTimeout(5000L) { paused.await() }
                assertFalse("Copy completed while paused", finished.await(150, java.util.concurrent.TimeUnit.MILLISECONDS))
                assertTrue(controlLocalMedia(taskId, if (cancel) "cancel" else "resume"))
                if (cancel) {
                    assertTrue(runCatching { result.await() }.exceptionOrNull() is kotlinx.coroutines.CancellationException)
                    assertEquals(0L, target.length())
                } else {
                    assertTrue(result.await().getBoolean("success"))
                    assertTrue(source.readBytes().contentEquals(target.readBytes()))
                }
                assertFalse(controlLocalMedia(taskId, "cancel"))
            } finally { result.cancel() }
        }
        exercise(false)
        exercise(true)
    }

    @Test fun emptyGraphAndDirectConnection() {
        val call = compile(JSONObject()).single()
        assertEquals("transcode", call.action)
        assertEquals(staged.path, call.path())
        assertTrue(call.terminal)
        assertEquals("copy", compile(chain()).single().params.getString("operation"))
        assertEquals("imageConvert", compile(chain(sink = mediaJson("format" to "jpg")), "image").single().params.getString("operation"))
    }

    @Test fun mergesAvSpeedAndSubtitleButPreservesSequentialDependenciesAndDocument() {
        val params = mediaJson("resolution" to "720p", "rate_mode" to "crf", "crf" to 18, "fps" to "custom",
            "fps_value" to 29.97, "vf_filters" to JSONArray().put("hflip"), "af_filters" to JSONArray().put("volume=2"))
        val doc = chain(node("v", "avProcess", params), node("s", "speed", mediaJson("speed" to 4)),
            node("sub", "subtitle", mediaJson("subtitle_file" to "/in/test.srt", "font_name" to "Sans")))
        val before = doc.toString()
        val merged = compile(doc).single()
        assertEquals("subtitle", merged.action)
        val options = merged.params.getJSONObject("video_options")
        assertEquals("[1280,720]", options.getJSONArray("resolution").toString())
        assertEquals(18, options.getInt("crf"))
        assertEquals(29.97, options.getDouble("framerate"), 0.001)
        assertEquals("setpts=0.250000*PTS", options.getJSONArray("vf_filters").getString(1))
        assertEquals("atempo=2.0,atempo=2.000000", options.getJSONArray("af_filters").getString(1))
        assertEquals("Sans", merged.params.getJSONObject("subtitle_options").getJSONObject("style").getString("font_name"))
        val serial = compile(doc, mode = "sequential")
        assertEquals(listOf("transcode", "transcode", "subtitle"), serial.map { it.action })
        assertEquals(listOf(false, false, true), serial.map { it.terminal })
        serial.zipWithNext().forEach { (first, second) -> assertEquals(first.path(), second.input()) }
        assertEquals(before, doc.toString())
        assertEquals(2, compile(chain(node("a", "speed"), node("b", "speed"))).size)
    }

    @Test fun fanOutIsIndependentAndCollisionsDoNotOverwrite() {
        val doc = chain(node("c", "clip", mediaJson("start_time" to 2, "end_time" to 6)), node("s", "speed"))
        doc.getJSONArray("nodes").put(node("other", "output"))
        doc.getJSONArray("connections").put(edge("c", "other"))
        staged.parentFile!!.mkdirs()
        File(staged.parentFile, "film.mp4").writeText("preserve")
        val calls = compile(doc)
        assertEquals(3, calls.size)
        assertEquals(calls.first().path(), calls[1].input())
        assertEquals(calls.first().input(), calls[2].input())
        assertEquals(listOf("film_2.mp4", "film_3.mp4"), calls.filter { it.terminal }.map { File(it.path()).name })
        assertEquals(3, calls.map { it.path() }.toSet().size)
        assertEquals("preserve", File(staged.parentFile, "film.mp4").readText())
    }

    @Test fun gateChainUsesThreeValuedLogicAndOrsMultipleEnableInputs() {
        val doc = chain(node("c", "clip"), node("s", "speed"))
        val nodes = doc.getJSONArray("nodes")
        val edges = doc.getJSONArray("connections")
        nodes.put(node("zero", "start").put("gate", "const0"))
        nodes.put(node("inv", "start").put("gateType", "not"))
        edges.put(edge("zero", "c", "control"))
        assertEquals(1, compile(doc).size)
        edges.put(edge("inv", "c", "control"))
        assertEquals(2, compile(doc).size)
        edges.put(edge("zero", "inv", "control"))
        assertEquals(2, compile(doc).size)
        edges.put(edge("zero", "s", "control"))
        assertTrue(compile(doc).isEmpty())
    }

    @Test fun gateTruthTablesAndOvernightRange() {
        val now = LocalDateTime.of(2026, 5, 7, 1, 30)
        fun gate(name: String, p: JSONObject = JSONObject()) = ExecutionNode(node(name, "start", p).put("gate", name))
        val zero = gate("const0").also { it.signal = false }
        val one = gate("const1").also { it.signal = true }
        for ((name, result) in mapOf("and" to false, "or" to true, "nand" to true, "nor" to false, "xor" to true, "xnor" to false)) {
            val logic = gate(name)
            logic.controls.addAll(listOf(one, zero))
            assertEquals(name, result, gateSignal(logic, now))
        }
        val timer = gate("timeTrigger", mediaJson("tt_date" to "2026-05-07", "tt_start" to "23:30", "tt_end" to "05:00"))
        assertEquals(true, gateSignal(timer, now))
        assertEquals(false, gateSignal(timer, now.plusDays(1)))
        assertEquals(false, gateSignal(gate("random", mediaJson("probability" to 0)), now))
        assertEquals(true, gateSignal(gate("random", mediaJson("probability" to 100)), now))
        assertEquals(true, gateSignal(gate("filenameMatch", mediaJson("text" to "Part.mp4", "pattern" to "ART")), now))
        assertEquals(true, gateSignal(gate("extensionMatch", mediaJson("text" to "Part.mp4", "pattern" to "MP4")), now))
    }

    @Test fun conditionUsesSourceEvenAfterAnotherStepAndSupportsStop() {
        val rule = mediaJson("condField" to "parentDir", "condOp" to "eq", "condValue" to "folder")
        val doc = chain(node("c", "clip"), node("s", "speed"), node("f", "videoFilter"),
            blocks = listOf(block("b", "condition", listOf("s"), rule)))
        assertEquals(3, compile(doc).size)
        rule.put("condValue", "somewhere else")
        val bypass = compile(doc)
        assertEquals(2, bypass.size)
        assertEquals(bypass[0].path(), bypass[1].input())
        rule.put("condElse", "stop")
        assertThrows(IllegalArgumentException::class.java) { compile(doc) }
        val file = temp.newFile("source.mp4").apply { writeText("12345") }
        rule.put("condField", "fileSize").put("condOp", "ge").put("condValue", "5")
        assertEquals(3, compileGraph(item(doc).copy(path = file.path), staged, work).size)
    }

    @Test fun loopsExpandByBlockNotCountWithCarryRangeAndRetryPolicy() {
        val first = block("one", "loop", listOf("a", "b"), mediaJson("count" to 3, "accumulate" to true,
            "retries" to 2, "onError" to "continue"))
        val second = block("two", "loop", listOf("c"), mediaJson("countMode" to "range", "from" to 5, "to" to 9, "step" to 2))
        val doc = chain(node("a", "audioVolume"), node("b", "audioDenoise"), node("c", "audioReverse"),
            sink = mediaJson("naming_mode" to "custom", "naming_value" to "take_{i:03}_{i0:02}_{n}", "output_dir" to "content://tree/out"),
            blocks = listOf(first, second))
        val calls = compile(doc, "audio")
        assertEquals(9, calls.size)
        assertTrue(calls.take(6).all { !it.terminal && it.retries == 2 && it.errorPolicy == "continue" })
        calls.take(6).zipWithNext().forEach { (a, b) -> assertEquals(a.path(), b.input()) }
        assertTrue(calls.takeLast(3).all { it.input() == calls[5].path() && it.terminal && it.outputDir == "content://tree/out" })
        assertEquals(listOf("take_005_00_3.mp3", "take_007_01_3.mp3", "take_009_02_3.mp3"),
            calls.takeLast(3).map { File(it.path()).name })
    }

    @Test fun manualSelectionAndIterationVariablesDoNotMutateOriginalParams() {
        val group = block("s", "selectiveLoop", listOf("a", "b"), mediaJson("count" to 2, "mode" to "manual",
            "selections" to JSONArray().put(mediaJson("nodeId" to "b"))))
        val p = mediaJson("vf_filters" to JSONArray().put("scale=iw*{i}:-2"))
        val doc = chain(node("a", "videoGeometry"), node("b", "avProcess", p), blocks = listOf(group))
        val calls = compile(doc)
        assertEquals(listOf("film_loop_1.mp4", "film.mp4"), calls.map { File(it.path()).name })
        assertEquals("scale=iw*2:-2", calls.last().options().getJSONArray("vf_filters").getString(0))
        assertEquals("scale=iw*{i}:-2", p.getJSONArray("vf_filters").getString(0))
    }

    @Test fun invalidGraphsRejectedBeforeDispatch() {
        val diamond = chain(node("a", "avProcess"))
        diamond.getJSONArray("connections").put(edge("start", "end"))
        val cycle = chain(node("a", "clip"), node("b", "speed"))
        cycle.getJSONArray("connections").put(edge("b", "a", "control"))
        val named = chain(node("a", "speed"))
        named.getJSONArray("connections").getJSONObject(0).put("fromPort", "port")
        val duplicate = chain(node("a", "clip"), node("a", "speed"))
        val loops = listOf(block("a", "loop", listOf("v"), JSONObject()), block("b", "group", listOf("v"), JSONObject()))
        for (bad in listOf(diamond, cycle, named, duplicate, chain(node("v", "avProcess"), blocks = loops),
            chain(node("a", "notRegistered")), chain(node("a", "audioVolume")), chain(node("a", "mediaCrop")),
            chain(node("a", "clip", mediaJson("start_time" to -5))), chain(node("a", "clip", mediaJson("end_time" to 1)),
                node("b", "clip", mediaJson("end_time" to 3))), chain(node("a", "videoCrop")), chain().put("_fppx3_read_only", true),
            chain(node("v", "avProcess"), blocks = listOf(block("a", "loop", listOf("v"), mediaJson("count" to 10001)))))) {
            assertNotNull(bad.toString(), graphValidationError(bad, "video"))
            assertThrows(IllegalArgumentException::class.java) { compile(bad) }
        }
        val huge = chain(*(0..5).map { node("n$it", "clip") }.toTypedArray(),
            blocks = listOf(block("big", "loop", (0..5).map { "n$it" }, mediaJson("count" to 10_000))))
        assertThrows(IllegalArgumentException::class.java) { compile(huge) }
    }

    @Test fun rejectsUnsafeExtensionsAndConfinesRequestedNamesToStagingDirectory() {
        val sink = mediaJson("naming_mode" to "custom", "naming_value" to "../../outside/part", "output_dir" to "/outside")
        val output = compile(chain(node("a", "speed"), sink = sink)).single()
        assertEquals(staged.parentFile, File(output.path()).parentFile)
        assertEquals("/outside", output.outputDir)
        sink.put("format", "../outside")
        assertThrows(IllegalArgumentException::class.java) { compile(chain(node("a", "speed"), sink = sink)) }
    }

    @Test fun streamCopySelectsCompatibleContainerAfterUpstreamEncoding() {
        val extract = node("e", "extractAudio", mediaJson("output_format" to "m4a", "audio_codec" to "copy"))
        val source = item(chain(extract, node("a", "audioEqualizer"))).copy(info = mediaJson("audio_codec" to "opus"))
        val calls = compileGraph(source, staged, work)
        assertTrue(calls.first().path().endsWith(".ogg"))
        assertEquals(calls.first().path(), calls.last().input())
        assertEquals("copy", calls.first().options().getString("audio_codec"))
        val reencoded = source.copy(graph = chain(node("v", "avProcess", mediaJson("audio_codec" to "aac")), extract))
        assertTrue(compileGraph(reencoded, staged, work).last().path().endsWith(".m4a"))
    }

    @Test fun mediaConversionFollowsIntermediateExtensionsAndKeepsCompressionContainer() {
        val doc = chain(node("a", "extractAudio", mediaJson("extract_mode" to "clip", "start_time" to "00:01:02.5", "end_time" to 66)),
            node("b", "audioConvert", mediaJson("audio_codec" to "flac", "output_format" to "flac", "sample_rate" to "48000")),
            node("c", "mediaCompress", mediaJson("media_type" to "audio", "level" to "strong")), sink = mediaJson("format" to "mp4"))
        val calls = compile(doc)
        assertTrue(calls[0].path().endsWith(".mka")) // Missing probe information uses the broad copy container.
        assertEquals(62.5, calls[0].options().getDouble("start_time"), 0.0)
        assertEquals(48000, calls[1].options().getInt("sample_rate"))
        assertEquals("media_compress", calls.last().action)
        assertTrue(calls.last().path().endsWith(".flac"))
        assertEquals("strong", calls.last().params.getString("level"))
        val image = compile(chain(node("a", "audioWaveform", mediaJson("output_format" to "jpeg"))), "audio").single()
        assertEquals("film_waveform.jpg", File(image.path()).name)
    }

    @Test fun outputPreviewTracksStreamCopyAndSequenceConversion() {
        val sink = mediaJson("format" to "keep")
        val graph = chain(node("e", "extractAudio", mediaJson("audio_codec" to "copy", "output_format" to "m4a")),
            node("a", "audioVolume"), sink = sink)
        val source = item(graph).copy(info = mediaJson("audio_codec" to "opus"))
        val audio = compileGraph(source, staged, work).last()
        assertEquals("libopus", audio.options().getString("audio_codec"))
        assertEquals("film.ogg", File(audio.path()).name)
        assertEquals("film.ogg", paramFilePreview(source.name, sink, graph, source.info))
        val sequence = chain(node("f", "frame", mediaJson("extract_mode" to "all")),
            node("i", "imageToVideo", mediaJson("output_format" to "mkv")), sink = sink)
        assertEquals("film.mkv", paramFilePreview(source.name, sink, sequence))
        assertEquals("film.mkv", File(compile(sequence).last().path()).name)
    }

    @Test fun keepingJpegCompressionDoesNotRenameTheExtension() {
        val graph = chain(node("c", "imageCompress", mediaJson("output_format" to "keep")))
        val source = item(graph, "image").copy(path = "/in/photo.jpeg", name = "photo.jpeg")
        assertEquals("photo.jpeg", File(compileGraph(source, staged, work).single().path()).name)
    }

    @Test fun everyConcreteOperationResolvesToARealHandler() {
        val groups = mapOf(
            "video" to "avProcess subtitle clip frame speed extractAudio concatMedia videoCrop videoFilter videoGeometry videoOverlay videoFrameRate videoDeinterlace videoReverse videoFade",
            "audio" to "audioConvert audioQuality audioSpeed audioVolume audioCompressor audioMetadata audioFade audioNormalize audioNoiseGate audioDenoise audioSilenceTrim audioSpectrum audioWaveform audioReverse audioEqualizer",
            "image" to "imageConvert imageToVideo imageCrop imageRotate imageScale imageBrightness imageNoise imageSharpen imageDenoise imageChannelExtract imageAdjust imageCompress",
        )
        val allowed = setOf("transcode", "subtitle", "extract_frame", "concat", "image_sequence", "media_compress", "remove_metadata", "local_ffmpeg")
        for ((kind, operations) in groups) {
            val generic = listOf("mediaConvert", "metadataStrip", "mediaCompress") +
                if (kind == "audio") emptyList() else listOf("mediaCrop", "mediaColor", "mediaSharpen", "mediaRotate", "mediaScale")
            val types = operations.split(' ') + generic + if (kind == "video") listOf("mediaOverlay") else emptyList()
            for (type in types) {
                val p = mediaJson("media_type" to kind, "crop_w" to 24, "crop_h" to 16, "overlay_path" to "/in/cover.png", "source" to "internal")
                val call = compile(chain(node("op", type, p)), kind).single()
                assertTrue(type, call.action in allowed && call.terminal && call.path().isNotEmpty())
                if (call.action == "local_ffmpeg") assertTrue(call.params.getString("operation").isNotBlank())
                if (call.action == "transcode") assertTrue(call.options().has("video_codec"))
            }
        }
    }

    @Test fun genericVideoFiltersUseCanonicalOrderAndSkipNeutralAdjustments() {
        fun filter(type: String, params: JSONObject): String = compile(chain(node("v", type, params)))
            .single().options().getJSONArray("vf_filters").getString(0)
        val p = mediaJson("media_type" to "video", "presets" to JSONArray(listOf("sharpen", "hue", "vignette",
            "brightness", "saturation", "gamma", "contrast")), "vignette_angle" to 0, "unsharp_amount" to 0)
        for (type in listOf("mediaColor", "mediaSharpen", "videoFilter")) assertEquals("null", filter(type, p))
        p.put("presets", JSONArray(listOf("grayscale", "contrast", "hue", "brightness", "contrast", "sharpen")))
            .put("eq_contrast", 4).put("eq_brightness", -0.25).put("hue_degrees", 30).put("unsharp_amount", 1.25)
        val before = p.toString()
        for (type in listOf("mediaColor", "mediaSharpen", "videoFilter")) {
            assertEquals("eq=brightness=-0.250,eq=contrast=4.000,hue=h=30.0," +
                "unsharp=luma_msize_x=5:luma_msize_y=5:luma_amount=1.250,hue=s=0", filter(type, p))
        }
        assertEquals(before, p.toString())
    }

    @Test fun filtersUseDecimalPointInAnyLocaleAndRespectClampValues() {
        val old = Locale.getDefault()
        try {
            Locale.setDefault(Locale.GERMANY)
            val doc = chain(node("a", "audioNormalize", mediaJson("target_i" to 3)), node("b", "audioEqualizer"),
                node("c", "audioSpeed", mediaJson("atempo" to 0.125)))
            val calls = compile(doc, "audio")
            assertEquals("loudnorm=I=-5.0:TP=-1.5:LRA=11.0", calls[0].audio())
            assertEquals(3, calls[1].options().getJSONArray("af_filters").length())
            assertEquals("atempo=0.5,atempo=0.5,atempo=0.500000", calls[2].audio())
            val filter = compile(chain(node("a", "mediaScale", mediaJson("media_type" to "video", "scale_mode" to "percent",
                "scale_percent" to 75, "rotate" to "90", "flip" to "both")))).single().options().getJSONArray("vf_filters").getString(0)
            assertEquals("scale=trunc(iw*0.7500/2)*2:-2,hflip,vflip,transpose=1", filter)
        } finally { Locale.setDefault(old) }
    }

    @Test fun streamCopyDoesNotForwardHiddenConversionSettings() {
        val params = mediaJson("video_codec" to "copy", "audio_codec" to "copy", "resolution" to "720p",
            "fps" to "30", "pix_fmt" to "yuv420p", "sample_rate" to "44100", "audio_channels" to "2")
        val opts = compile(chain(node("v", "avProcess", params))).single().options()
        for (key in listOf("resolution", "framerate", "pix_fmt", "sample_rate", "audio_channels")) {
            assertFalse(key, opts.has(key))
        }
        assertEquals("720p", params.getString("resolution"))
    }

    @Test fun importedTimestampsUseTheSameUnitsAndBoundsAsTheEditor() {
        for (mode in listOf("clip", "range")) {
            val p = mediaJson("extract_mode" to mode, "start_time" to "00:01:02,25", "end_time" to "1:07.5")
            val original = p.toString()
            val form = formParams("extractAudio", p, null)
            assertEquals("clip", form.getString("extract_mode"))
            for (values in listOf(p, form)) {
                val opts = compile(chain(node("e", "extractAudio", values))).single().options()
                val interval = opts.getDouble("start_time") to opts.getDouble("end_time")
                assertEquals(62.25 to 67.5, interval)
                assertEquals(interval, audioPreviewRange(values, 120.0))
            }
            assertEquals(original, p.toString())
            p.put("end_time", 60)
            assertThrows(IllegalArgumentException::class.java) { compile(chain(node("e", "extractAudio", p))) }
        }
        assertThrows(IllegalArgumentException::class.java) {
            compile(chain(node("c", "clip", mediaJson("start_time" to "00:60:00"))))
        }
    }

    @Test fun unknownAudioExtractionModeNeverFallsBackToFullTrack() {
        val p = mediaJson("extract_mode" to "all", "start_time" to 1.25, "end_time" to 2.5)
        val doc = chain(node("e", "extractAudio", p))
        assertNotNull(graphValidationError(doc, "video"))
        assertThrows(IllegalArgumentException::class.java) { compile(doc) }
        assertTrue(audioPreviewRange(formParams("extractAudio", p, null), 10.0).first.isNaN())
        p.put("extract_mode", "full")
        val full = compile(chain(node("e", "extractAudio", p))).single().options()
        assertFalse(full.has("start_time") || full.has("end_time"))
        assertEquals(0.0 to 10.0, audioPreviewRange(p, 10.0))
        p.put("extract_mode", "range")
        assertEquals("range", formParams("frame", p, null).getString("extract_mode"))
    }

    @Test fun orderedContainerFilesAndPerIndexSelection() {
        val concat = node("join", "concatMedia", mediaJson("mode" to "reencode", "files" to JSONArray(listOf("/1.mp4", "/in/Folder/film.mp4", "/3.mp4"))))
        val doc = chain(node("clip", "clip"), concat)
        val calls = compile(doc)
        assertEquals(listOf("/1.mp4", calls.first().path(), "/3.mp4"), calls.last().params.getJSONArray("files").graphStrings())
        assertEquals("h264", calls.last().options().getString("video_codec"))
        val selected = chain(node("s", "speed", mediaJson("container_file_select" to "select", "container_selected_indices" to "1,3-5")))
        fun size(i: Int) = compileGraph(item(selected).copy(info = mediaJson("container_index" to i)), staged, work).size
        assertEquals(0, size(2))
        assertEquals(1, size(3))
    }

    @Test fun webmDefaultsAndExplicitSelectionsRespectDeviceEncoders() {
        val all = setOf("av1_mediacodec", "vp8_mediacodec", "vp9_mediacodec", "h264_mediacodec")
        val av = nodeCatalog().first { it.type == "avProcess" }.defaults
        val webm = videoDefaults("webm", av, all)
        assertEquals("vp9_mediacodec", webm.getString("video_codec"))
        assertEquals("Android", webm.getString("gpu"))
        assertEquals("libopus", webm.getString("audio_codec"))
        assertEquals("auto", av.getString("audio_codec"))
        assertEquals("vp8_mediacodec", videoDefaults("webm", av, all - "vp9_mediacodec").getString("video_codec"))
        assertEquals("av1_mediacodec", videoDefaults("webm", av, setOf("av1_mediacodec")).getString("video_codec"))
        assertThrows(IllegalArgumentException::class.java) { videoDefaults("webm", av, setOf("h264_mediacodec")) }
        for (codec in listOf("libx264", "libx265", "libvpx-vp9", "libsvtav1", "libaom-av1")) {
            assertThrows(IllegalArgumentException::class.java) { videoDefaults("webm", mediaJson("video_codec" to codec), all) }
        }
        for (codec in listOf("aac", "vorbis", "libvorbis")) {
            assertThrows(IllegalArgumentException::class.java) { videoDefaults("webm", mediaJson("audio_codec" to codec), all) }
        }
        val vp9 = mediaJson("video_codec" to "vp9")
        assertThrows(IllegalArgumentException::class.java) { videoDefaults("webm", vp9, setOf("vp8_mediacodec")) }
        assertEquals("vp9_mediacodec", videoDefaults("webm", vp9, all).getString("video_codec"))
        assertEquals("vp9", vp9.getString("video_codec"))
        assertThrows(IllegalArgumentException::class.java) { videoDefaults("mp4", mediaJson("video_codec" to "vp8"), all) }
        assertThrows(IllegalArgumentException::class.java) { videoDefaults("mov", vp9, all) }
    }

    @Test fun mediaCodecDefaultsToNv12AndRejectsP010FromLegacyParams() {
        val hardware = setOf("h264_mediacodec")
        fun map(p: JSONObject) = mapMediaCall(
            listOf(ExecutionNode(node("a", "avProcess", p))), JSONObject(), "in", "mp4", "video", "video", hardware,
        ).options()

        val defaults = map(mediaJson("video_codec" to "h264_mediacodec", "gpu" to "Android", "pix_fmt" to "auto"))
        assertEquals("nv12", defaults.getString("pix_fmt"))
        val supportedEightBit = map(mediaJson("video_codec" to "h264_mediacodec", "gpu" to "Android", "pix_fmt" to "yuv420p"))
        assertEquals("yuv420p", supportedEightBit.getString("pix_fmt"))
        assertThrows(IllegalArgumentException::class.java) {
            map(mediaJson("video_codec" to "h264_mediacodec", "gpu" to "Android", "pix_fmt" to "p010le"))
        }
    }

    @Test fun webmUsesSameEncoderForSequenceReverseAndFade() {
        val hardware = setOf("vp8_mediacodec")
        val sequence = node("i", "imageToVideo", mediaJson("output_format" to "webm", "video_codec" to "auto"))
        val call = mapMediaCall(listOf(ExecutionNode(sequence)), mediaJson("input" to "a.png"), "a.png",
            "webm", "image", "video", hardware)
        assertEquals("vp8_mediacodec", call.options().getString("video_codec"))
        assertEquals("libopus", call.options().getString("audio_codec"))
        assertEquals("nv12", call.options().getString("pix_fmt"))
        val track = mediaJson("codec_type" to "video", "duration" to 1, "width" to 64, "height" to 64,
            "pix_fmt" to "yuv420p10le", "avg_frame_rate" to "24/1")
        val timeline = MediaTimeline(mediaJson("streams" to JSONArray().put(track)))
        for (op in listOf("videoReverse", "videoFade")) {
            val step = listOf(ExecutionNode(node("v", op)))
            val params = mapMediaCall(step, JSONObject(), "in", "webm", "video", "video", hardware).options()
            val args = timeline.videoArguments(params, op == "videoReverse", "webm", "in", "out", hardware)
            assertEquals("vp8_mediacodec", args[args.indexOf("-c:v") + 1])
            assertEquals("libopus", args[args.indexOf("-c:a") + 1])
            assertEquals("nv12", args[args.indexOf("-pix_fmt") + 1])
            assertTrue("-b:v" in args && "-crf" !in args)
            assertThrows(IllegalArgumentException::class.java) {
                mapMediaCall(step, JSONObject(), "in", "webm", "video", "video", emptySet())
            }
        }
    }

    @Test fun missingEncodersAreRejectedBeforeNativeCallsAndCopyNeedsNoEncoder() {
        val p = mediaJson("video_codec" to "libaom-av1")
        assertThrows(IllegalArgumentException::class.java) { compile(chain(node("a", "avProcess", p))) }
        assertThrows(IllegalArgumentException::class.java) { compile(chain(node("i", "imageToVideo", p)), "image") }
        assertThrows(IllegalArgumentException::class.java) { compile(chain(node("e", "audioConvert",
            mediaJson("audio_codec" to "libvorbis", "output_format" to "ogg"))), "audio") }
        val copy = mediaJson("video_codec" to "copy", "audio_codec" to "copy")
        val graph = chain(node("a", "avProcess", copy), sink = mediaJson("format" to "webm"))
        val item = item(graph).copy(info = mediaJson("codec" to "vp8", "audio_codec" to "vorbis"))
        val options = compileGraph(item, staged, work).single().options()
        assertEquals("copy", options.getString("audio_codec"))
        assertEquals("copy", options.getString("video_codec"))
        assertThrows(IllegalArgumentException::class.java) { compileGraph(item.copy(info =
            mediaJson("codec" to "h264", "audio_codec" to "aac")), staged, work) }
    }

    @Test fun imageSequenceRejectsNonImageInputsBeforeExecution() {
        assertTrue(isImageSequencePath("/in/photo.HEIC"))
        assertTrue(isImageSequencePath("/in/photo.avif"))
        assertFalse(isImageSequencePath("/in/video.mp4"))
        val call = MediaCall("image_sequence", mediaJson(
            "files" to JSONArray(listOf("/in/photo.mp4")),
        ))
        assertThrows(IllegalArgumentException::class.java) { resolveMediaParams(call) }
    }

    @Test fun directoryIsExpandedAfterExtractionNotBefore() {
        val calls = compile(chain(node("a", "frame", mediaJson("extract_mode" to "range", "range_end" to 4)),
            node("b", "imageToVideo", mediaJson("framerate" to 8))))
        val frames = File(calls[0].path())
        assertFalse(frames.exists())
        assertEquals("local_ffmpeg", calls[0].action)
        assertEquals("image_sequence", calls[1].action)
        frames.mkdirs()
        for (name in listOf("02.png", "01.png")) File(frames, name).writeText(name)
        val actual = resolveMediaParams(calls[1]).getJSONArray("files").graphStrings()
        assertEquals(listOf("01.png", "02.png"), actual.map { File(it).name })
        assertEquals(frames.path, calls[1].params.getJSONArray("files").getString(0))
    }

    @Test fun pluginPreservesFullNodeAndChecksPortsAndRestrictions() {
        val snapshot = mediaJson("input_types" to JSONArray().put("video"), "output_type" to "image",
            "IO" to mediaJson("inputs" to 1, "outputs" to 1))
        val plugin = node("p", "plugin", mediaJson("_plugin" to mediaJson("id" to "pkg", "node" to "capture", "snapshot" to snapshot),
            "values" to mediaJson("title" to "sample"))).put("extra", 42)
        val doc = chain(plugin, node("i", "imageSharpen"))
        val calls = compile(doc)
        assertEquals("plugin_node", calls.first().action)
        val payload = calls.first().params.getJSONObject("node")
        assertEquals(42, payload.getInt("extra"))
        assertEquals("video", payload.getString("__input_media_type"))
        assertEquals(item(doc).path, payload.getString("__source_path"))
        assertFalse(plugin.has("__source_path"))
        assertTrue(calls.first().path().endsWith(".png"))
        assertEquals(calls.first().path(), calls.last().input())
        val deny = JSONArray().put(mediaJson("builtin_type" to "imageSharpen"))
        snapshot.put("connection_rules", mediaJson("downstream" to mediaJson("deny" to deny)))
        assertNotNull(graphValidationError(doc, "video"))
    }

    @Test fun brightnessRangeUsesBoundsInsteadOfFixedValue() {
        val p = mediaJson("brightness_mode" to "range", "range_min" to 0.25, "range_max" to 0.25, "brightness" to -0.4)
        fun filter(): String {
            val cmd = imageArguments("imageBrightness", p, "png", "a", "b")
            return cmd[cmd.indexOf("-vf") + 1]
        }
        assertEquals("eq=brightness=0.2500", filter())
        p.put("brightness_mode", "value")
        assertEquals("eq=brightness=-0.4000", filter())
    }

    @Test fun imageFiltersFollowTheFormAndReadQtChannelNamesWithoutRewritingTheGraph() {
        fun filter(op: String, p: JSONObject = JSONObject()): String {
            val args = imageArguments(op, p, "png", "in.png", "out.png")
            return args[args.indexOf("-vf") + 1]
        }
        assertEquals("transpose=1", filter("imageRotate"))
        assertEquals("noise=alls=10:allf=u", filter("imageNoise"))
        assertEquals("nlmeans=s=3.0", filter("imageDenoise"))
        assertEquals("colorchannelmixer=rr=1:gg=0:bb=0", filter("imageChannelExtract"))
        val noise = mediaJson("noise_mode" to "random", "random_min" to 20, "random_max" to 20)
        assertEquals("noise=alls=20:allf=u", filter("imageNoise", noise))
        for (method in listOf("gray", "isolate")) {
            val params = mediaJson("extract_method" to method, "channel" to "g")
            assertEquals("isolate", formParams("imageChannelExtract", params, null).getString("extract_method"))
            assertEquals("format=rgba,extractplanes=g", filter("imageChannelExtract", params))
            assertEquals(method, params.getString("extract_method"))
        }
        assertNotNull(graphValidationError(chain(node("ch", "imageChannelExtract", mediaJson("extract_method" to "bad"))), "image"))
    }

    @Test fun noOpImagesAndMissingOverlaysPreserveTheActualProduct() {
        val neutral = node("c", "mediaColor", mediaJson("media_type" to "image", "gamma" to 1))
        assertEquals("copy", compile(chain(neutral), "image").single().params.getString("operation"))
        val jpg = compile(chain(neutral, sink = mediaJson("format" to "jpg")), "image").single()
        assertEquals("imageAdjust", jpg.params.getString("operation"))
        assertTrue(jpg.path().endsWith(".jpg"))
        val frames = compile(chain(node("f", "frame", mediaJson("extract_mode" to "all")), neutral))
        assertEquals("imageAdjust", frames.last().params.getString("operation"))
        val empty = node("watermark", "mediaOverlay", mediaJson("media_type" to "video", "overlay_path" to " "))
        assertEquals("copy", compile(chain(empty)).single().params.getString("operation"))
        val video = compile(chain(node("v", "videoFilter"), empty)).single()
        assertTrue(video.terminal && !video.options().has("overlay_input"))
        val overlay = compile(chain(node("logo", "videoOverlay", mediaJson("overlay_path" to "/in/a b.png",
            "position" to "top-right", "opacity" to 0.5, "overlay_scale" to 25, "margin" to 12)))).single()
        assertEquals("/in/a b.png", overlay.options().getString("overlay_input"))
        assertEquals("[1:v]scale=iw*0.2500:-2,format=rgba,colorchannelmixer=aa=0.500[ovr];[0:v][ovr]overlay=W-w-12:12[v]",
            overlay.options().getJSONArray("vf_filters").getString(0))
    }

    @Test fun absoluteImageTargetsUseOneOrBothDimensionsAndRejectInvalidNumbers() {
        val p = mediaJson("media_type" to "image", "scale_mode" to "absolute", "target_h" to 29)
        assertEquals("scale=58:29", absoluteImageScale(p, 200, 100))
        assertEquals(null, graphValidationError(chain(node("s", "mediaScale", p)), "image"))
        for (invalid in listOf(0, -1, 1.5, 4294967297L, "12")) {
            p.put("target_w", invalid)
            assertNotNull(graphValidationError(chain(node("s", "mediaScale", p)), "image"))
            assertThrows(IllegalArgumentException::class.java) { absoluteImageScale(p, 200, 100) }
        }
    }

    @Test fun hostImageChainMeasuresTheRotatedIntermediateAndExtractsRealPixels() = kotlinx.coroutines.runBlocking {
        org.junit.Assume.assumeTrue(System.getProperty("ffmpegpp.host") == "true")
        fun binary(name: String) = System.getenv("PATH").orEmpty().split(File.pathSeparator).map { File(it, name) }.first { it.canExecute() }
        val input = temp.newFile("图 100%.ppm")
        input.outputStream().use { out ->
            out.write("P6\n80 40\n255\n".toByteArray())
            repeat(80 * 40) { out.write(byteArrayOf(35, 93, 11)) }
        }
        val graph = chain(node("convert", "imageConvert"), node("r", "mediaRotate", mediaJson("media_type" to "image")),
            node("s", "mediaScale", mediaJson("media_type" to "image", "scale_mode" to "absolute", "target_w" to 14)),
            node("ch", "imageChannelExtract", mediaJson("channel" to "g", "extract_method" to "gray")))
        val calls = compileGraph(item(graph, "image").copy(path = input.path, name = input.name), staged, work)
        for (call in calls) assertTrue(executeMediaTools(binary("ffmpeg"), binary("ffprobe"), call, input.path) {}.getBoolean("success"))
        val child = ProcessBuilder("ffmpeg", "-v", "error", "-i", calls.last().path(), "-f", "rawvideo", "-pix_fmt", "gray", "pipe:1").start()
        val pixels = child.inputStream.readBytes()
        assertEquals(0, child.waitFor())
        assertEquals(14 * 28, pixels.size)
        assertTrue(pixels.all { it.toInt() == 93 })
    }

    @Test fun imageGeometryQualityAndFrameRange() {
        val p = mediaJson("target_w" to 120, "target_h" to 120, "fit" to "cover")
        assertEquals("scale=214:120,crop=120:120:(iw-ow)/2:(ih-oh)/2", absoluteImageScale(p, 1920, 1080))
        assertEquals("scale=120:67", absoluteImageScale(p.put("fit", "contain"), 1920, 1080))
        assertEquals("scale=32:16", absoluteImageScale(p.put("fit", "inside"), 32, 16))
        val cmd = imageArguments("imageCompress", mediaJson("quality" to 100), "jpg", "100%.png", "a.jpg")
        assertEquals("2", cmd[cmd.indexOf("-q:v") + 1])
        assertTrue("-pattern_type" in cmd)
        val frames = frameArguments(mediaJson("extract_mode" to "range", "range_start" to 2, "range_end" to 5), "video", "pattern")
        assertEquals("3.0", frames[frames.indexOf("-t") + 1])
    }

    @Test fun reversalPreservesKnownFrameRateWithoutForcingVariableOrDelayedTracks() {
        val v = mediaJson("index" to 0, "codec_type" to "video", "duration" to 1, "width" to 96, "height" to 64,
            "pix_fmt" to "yuv420p", "avg_frame_rate" to "12/1", "r_frame_rate" to "12/1", "nb_frames" to "12")
        val streams = JSONArray().put(v)
        fun args() = MediaTimeline(mediaJson("streams" to streams)).videoArguments(JSONObject(), true, "mp4", "in", "out")
        assertEquals(listOf("-r", "12/1", "-fps_mode", "cfr", "out"), args().takeLast(5))
        v.put("r_frame_rate", "24/1")
        assertEquals("passthrough", args().dropLast(1).last())
        v.put("r_frame_rate", "12/1")
        streams.put(mediaJson("index" to 1, "codec_type" to "audio", "duration" to 2, "sample_rate" to 48000, "channels" to 2))
        assertEquals("passthrough", args().dropLast(1).last())
    }

    @Test fun timelineUsesAllAudioStreamsAndBoundsDecodedMemory() {
        val video = mediaJson("index" to 0, "codec_type" to "video", "duration" to 2, "width" to 64, "height" to 64,
            "pix_fmt" to "yuv420p", "avg_frame_rate" to "25/1")
        fun audio(index: Int, start: Double) = mediaJson("index" to index, "codec_type" to "audio", "start_time" to start,
            "duration_ts" to 48000, "time_base" to "1/48000", "sample_rate" to 48000, "channels" to 2)
        val probe = mediaJson("streams" to JSONArray(listOf(video, audio(1, 0.0), audio(2, 0.5))))
        val reverse = MediaTimeline(probe).videoArguments(JSONObject(), true, "mp4", "a", "b")
        val filters = reverse[reverse.indexOf("-filter_complex") + 1]
        assertTrue("[0:1]areverse,asetpts=PTS-STARTPTS+1.000000/TB[a0]" in filters)
        assertTrue("[0:2]areverse,asetpts=PTS-STARTPTS+0.500000/TB[a1]" in filters)
        val fade = MediaTimeline(probe).videoArguments(mediaJson("fade_out" to 0.5), false, "mp4", "a", "b")
        assertTrue(fade.any { "fade=t=out:st=1.500:d=0.500" in it })
        video.put("width", 3840).put("height", 2160)
        assertThrows(IllegalArgumentException::class.java) { MediaTimeline(probe).videoArguments(JSONObject(), true, "mp4", "a", "b") }
        probe.put("format", mediaJson("duration" to 3600))
        assertThrows(IllegalArgumentException::class.java) { MediaTimeline(probe).visualization(JSONObject(), false, "png", "a", "b") }
    }
}
