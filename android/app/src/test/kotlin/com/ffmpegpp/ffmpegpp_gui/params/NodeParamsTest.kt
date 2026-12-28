package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class NodeParamsTest {
    private val info = JSONObject().put("width", 1920).put("height", 1080).put("duration", 37.125)

    @Test fun catalogueMatchesAllBuiltinTypesAndDoesNotReuseMutableDefaults() {
        val expected = """
            start avProcess subtitle clip frame speed imageConvert audioConvert audioQuality audioSpeed audioVolume
            audioCompressor audioMetadata extractAudio concatMedia imageToVideo imageCrop imageRotate imageScale
            imageBrightness imageNoise imageSharpen imageDenoise imageChannelExtract videoCrop videoFilter videoGeometry
            videoOverlay audioFade imageAdjust mediaConvert mediaScale mediaCrop mediaRotate mediaColor mediaSharpen
            mediaOverlay output imageCompress audioNormalize audioNoiseGate videoFrameRate metadataStrip audioDenoise
            audioSilenceTrim videoDeinterlace audioSpectrum audioWaveform audioReverse videoReverse audioEqualizer
            videoFade mediaCompress
        """.trimIndent().split(Regex("[ ]+|\n")).filter(String::isNotEmpty).toSet()
        val catalog = nodeCatalog()
        assertEquals(53, catalog.size)
        assertEquals(expected, catalog.map { it.type }.toSet())
        assertTrue(catalog.all { it.zh.isNotBlank() && it.en.isNotBlank() })
        catalog.first { it.type == "videoFilter" }.defaults.getJSONArray("presets").put("hue")
        val next = nodeCatalog().associateBy { it.type }
        assertEquals(0, next.getValue("videoFilter").defaults.getJSONArray("presets").length())
        assertEquals("balanced", next.getValue("mediaCompress").defaults.getString("level"))
        assertEquals("keep", next.getValue("output").defaults.getString("format"))
        assertEquals(-1, next.getValue("videoDeinterlace").defaults.getInt("parity"))
        assertEquals("#FFFFFF", next.getValue("subtitle").defaults.getString("font_color"))
        assertNull(paramEditor("plugin", JSONObject()))
        assertNull(paramEditor("future", JSONObject()))
    }

    @Test fun genericBranchesResolveAndOnlyAcceptSupportedKinds() {
        assertEquals(9, paramBranches.size)
        val catalog = nodeCatalog().map { it.type }.toSet()
        for ((type, branches) in paramBranches) {
            assertTrue(type in catalog)
            for ((kind, target) in branches) {
                val source = JSONObject().put("node_name", "test").put("container_file_select", "select")
                    .put("container_selected_indices", "1,2").put("node_color", 0xFF3B82F6L)
                val out = changeParamKind(type, source, kind, info)
                assertEquals(target, paramEditor(type, out))
                assertTrue(target in catalog)
                assertEquals(kind, out.getString("media_type"))
                assertEquals("test", out.getString("node_name"))
                assertEquals(0xFF3B82F6L, out.getLong("node_color"))
                assertEquals("1,2", out.getString("container_selected_indices"))
                assertFalse(source.has("media_type"))
            }
        }
        assertFalse(changeParamKind("mediaCrop", JSONObject(), "audio", info).has("media_type"))
        assertNull(paramEditor("mediaOverlay", JSONObject().put("media_type", "image")))
    }

    @Test fun switchingKindPrunesOtherBranchesIncludingOverloadedKeys() {
        val video = changeParamKind("mediaScale", JSONObject(), "video", info).put("scale_mode", "width")
        val image = changeParamKind("mediaScale", video, "image", info)
        assertEquals("factor", image.getString("scale_mode"))
        assertFalse(image.has("scale_width"))
        assertFalse(image.has("flip"))
        assertEquals(1.0, image.getDouble("scale_factor"), 0.0)
        val convert = changeParamKind("mediaConvert", JSONObject().put("output_format", "png").put("quality", 99), "audio", info)
        assertEquals("m4a", convert.getString("output_format"))
        assertFalse(convert.has("quality"))
        val strip = changeParamKind("metadataStrip", JSONObject().put("remove_cover", true), "video", info)
        assertFalse(strip.has("remove_cover"))
        assertFalse(strip.getBoolean("keep_chapters"))
        val compressed = changeParamKind("mediaCompress", JSONObject().put("level", "strong"), "image", info)
        assertEquals("strong", compressed.getString("level"))
    }

    @Test fun absoluteScaleKeepsAnOmittedAxisOnReselectionAndModeChanges() {
        val initial = editParam("imageScale", JSONObject(), "scale_mode", "absolute")
        assertEquals(1920, initial.getInt("target_w"))
        assertEquals(1080, initial.getInt("target_h"))
        assertEquals("contain", initial.getString("fit"))
        for (omitted in listOf("target_h", "target_w")) {
            val single = editParam("imageScale", initial, omitted, null).put("fit", "inside")
            val other = if (omitted == "target_h") "target_w" else "target_h"
            for (mode in listOf("absolute", "factor", "random")) {
                val changed = editParam("imageScale", single, "scale_mode", mode)
                val restored = editParam("imageScale", changed, "scale_mode", "absolute")
                assertFalse(restored.has(omitted))
                assertEquals(initial.getInt(other), restored.getInt(other))
                assertEquals("inside", restored.getString("fit"))
            }
        }
    }

    @Test fun timingAndCropDefaultsUseSourceWithoutOverwritingExistingEdits() {
        val clip = JSONObject().put("start_time", 3.25)
        val updated = formParams("clip", clip, info)
        assertEquals(3.25, updated.getDouble("start_time"), 0.0)
        assertEquals(37.125, updated.getDouble("end_time"), 0.0)
        assertFalse(clip.has("end_time"))
        assertEquals(37.125, formParams("frame", JSONObject(), info).getDouble("range_end"), 0.0)
        assertFalse(formParams("extractAudio", JSONObject(), null).has("end_time"))
        val crop = formParams("imageCrop", JSONObject().put("crop_w", 640), info)
        assertEquals(640, crop.getInt("crop_w"))
        assertEquals(1080, crop.getInt("crop_h"))
        val reset = formParams("imageCrop", crop.put("node_name", "photo"), info, reset = true)
        assertEquals(1920, reset.getInt("crop_w"))
        assertEquals("photo", reset.getString("node_name"))
    }

    @Test fun editingPreservesUnknownDataAndUndoSnapshot() {
        val p = JSONObject().put("opaque", JSONArray().put(JSONObject().put("flag", true)))
        val out = editParam("imageConvert", p, "quality", 84)
        out.getJSONArray("opaque").getJSONObject(0).put("flag", false)
        assertTrue(p.getJSONArray("opaque").getJSONObject(0).getBoolean("flag"))
        assertFalse(p.has("quality"))
        assertEquals(84, out.getInt("quality"))
        assertFalse(editParam("imageConvert", out, "quality", null).has("quality"))
    }

    @Test fun rateModeSwitchesAndCodecLimitsAreAtomic() {
        val bitrate = editParam("avProcess", JSONObject(), "rate_mode", "bitrate")
        assertEquals(2000, bitrate.getInt("video_bitrate"))
        val crf = editParam("avProcess", bitrate, "rate_mode", "crf")
        assertFalse(crf.has("video_bitrate"))
        assertEquals(23, crf.getInt("crf"))
        val av1 = editParam("avProcess", crf.put("crf", 61), "video_codec", "av1_mediacodec")
        assertEquals(61, av1.getInt("crf"))
        assertEquals("Android", av1.getString("gpu"))
        assertEquals("av1_mediacodec", editParam("avProcess", av1, "gpu", "CPU").getString("video_codec"))
        // Switching the device must not silently replace an explicit codec.
        val auto = editParam("avProcess", JSONObject(), "gpu", "Android")
        assertEquals("auto", auto.getString("video_codec"))
        val cpu = editParam("avProcess", JSONObject().put("video_codec", "h264_mediacodec"), "gpu", "CPU")
        assertEquals("libx264", cpu.getString("video_codec"))
        assertFalse(editParam("avProcess", cpu, "rate_mode", "keep").has("crf"))
    }

    @Test fun codecCapabilitiesMapMimeTypesAndRejectDisabledSoftwareEncoders() {
        assertEquals("h264_mediacodec", mediaCodecVideoOption("VIDEO/AVC"))
        assertEquals("vp8_mediacodec", mediaCodecVideoOption("video/x-vnd.on2.vp8"))
        assertEquals(setOf("vp9_mediacodec", "av1_mediacodec"),
            mediaCodecVideoOptions(listOf("video/x-vnd.on2.vp9", "video/av01", "audio/opus")))
        assertEquals("libx264rgb", resolveVideoCodec("libx264rgb", "mkv", "CPU", emptySet()))
        assertThrows(IllegalArgumentException::class.java) { resolveVideoCodec("libvpx-vp9", "mkv", "CPU", emptySet()) }
        assertTrue(supportedVideoCodecOptions("webm", emptySet()).isEmpty())
        assertEquals(listOf("vp8_mediacodec"), supportedVideoCodecOptions("webm", setOf("vp8_mediacodec", "h264_mediacodec")))
        assertThrows(IllegalArgumentException::class.java) { requireSupportedAudioCodec("libvorbis") }
        assertFalse("libvorbis" in paramAudioCodecs)
    }

    @Test fun audioAndVideoPresetsEmitTheirExpectedTypes() {
        val bitrate = editParam("avProcess", JSONObject(), "audio_bitrate_mode", "192")
        assertEquals("preset", bitrate.getString("audio_bitrate_mode"))
        assertEquals(192, bitrate.getInt("audio_bitrate"))
        val audio = editParam("audioQuality", JSONObject(), "bitrate_mode", "320")
        assertEquals("320", audio.getString("bitrate_mode"))
        assertEquals(320, audio.getInt("audio_bitrate"))
        assertFalse(editParam("audioQuality", audio, "bitrate_mode", "keep").has("audio_bitrate"))
        val fps = editParam("videoFrameRate", JSONObject(), "fps_preset", "23.976")
        assertEquals(23.976, fps.getDouble("fps"), 0.0)
        assertEquals("custom", formParams("videoFrameRate", JSONObject().put("fps", 40), null).getString("fps_preset"))
        val mp3 = editParam("extractAudio", JSONObject(), "output_format", "mp3")
        assertEquals("libmp3lame", mp3.getString("audio_codec"))
    }

    @Test fun metadataSelectionAndRemovalAreExclusive() {
        val p = JSONObject().put("cover_path", "old.png").put("lyrics_path", "song.lrc")
        val cleared = editParam("audioMetadata", p, "remove_cover", true)
        assertEquals("", cleared.getString("cover_path"))
        assertEquals("song.lrc", cleared.getString("lyrics_path"))
        assertFalse(editParam("audioMetadata", cleared, "cover_path", "new.png").getBoolean("remove_cover"))
        assertEquals("", editParam("audioMetadata", p, "remove_lyrics", true).getString("lyrics_path"))
    }

    @Test fun timestampsRoundTripAndRejectInvalidRanges() {
        for (seconds in listOf(0.0, 1.23, 60.001, 3600.111, 360001.21)) {
            assertEquals(seconds, parseParamTime(paramTimestamp(seconds))!!, 0.0001)
        }
        assertEquals("00:01:00.000", paramTimestamp(59.9999))
        assertEquals(62.25, parseParamTime("01:02,25")!!, 0.0)
        listOf("", "NaN", "Infinity", "-1", "00:60:03", "1:2:3:4", "0:60").forEach { assertNull(parseParamTime(it)) }
    }

    @Test fun extractAudioPreviewTracksTheSelectedIntervalAndLegacyTimestamps() {
        val p = JSONObject().put("extract_mode", "clip").put("start_time", "00:01:02,25").put("end_time", "1:07.5")
        val form = formParams("extractAudio", p, null)
        assertEquals(62.25, form.getDouble("start_time"), 0.0)
        assertEquals(62.25 to 67.5, audioPreviewRange(form, 120.0))
        assertEquals(62.25 to 65.0, audioPreviewRange(form, 65.0))
        assertEquals("00:01:02,25", p.getString("start_time"))
        form.remove("end_time")
        assertEquals(62.25 to 92.25, audioPreviewRange(form, 0.0))
        form.put("extract_mode", "full")
        assertEquals(0.0 to 120.0, audioPreviewRange(form, 120.0))
        assertEquals(0.0 to 30.0, audioPreviewRange(form, Double.NaN))
    }

    @Test fun orderRequiresUniqueOneBasedIndicesAndSupportsSubsets() {
        assertTrue(validParamOrder("3， 1, 2", 3))
        assertFalse(validParamOrder("1,3", 3))
        assertTrue(validParamOrder("1,3", 3, false))
        for (text in listOf("", "1,1", "0,1", "1,2,4", "3,,1", "2.5")) assertFalse(validParamOrder(text, 3))
    }

    @Test fun previewFollowsDataEdgesAndDoesNotLoopOnCycles() {
        val nodes = JSONArray().put(JSONObject().put("type", "output").put("id", "out"))
            .put(JSONObject().put("type", "mediaConvert").put("id", "audio")
                .put("params", JSONObject().put("media_type", "audio").put("output_format", "ogg")))
        val graph = JSONObject().put("nodes", nodes).put("connections", JSONArray()
            .put(JSONObject().put("from", "audio").put("to", "out")))
        val p = JSONObject().put("naming_mode", "suffix")
        assertEquals("a.b_processed.ogg", paramFilePreview("a.b.mkv", p, graph))
        p.put("format", "avi").put("naming_mode", "custom").put("naming_value", "chosen.mov")
        assertEquals("chosen.mov.ogg", paramFilePreview("a.mkv", p, graph))
        p.put("naming_value", " ")
        assertEquals("a.ogg", paramFilePreview("a.mkv", p, graph))
        assertEquals("a.avi", paramFilePreview("a.mkv", p))
        graph.getJSONArray("connections").getJSONObject(0).put("from", "out")
        assertEquals("a.mkv", paramFilePreview("a.mkv", JSONObject(), graph))
    }

    @Test fun previewUsesWaveformSuffixAndFrameFolders() {
        val input = JSONObject().put("id", "source").put("type", "audioWaveform")
        val output = JSONObject().put("id", "out").put("type", "output")
        val graph = JSONObject().put("nodes", JSONArray().put(input).put(output))
            .put("connections", JSONArray().put(JSONObject().put("from", "source").put("to", "out")))
        assertEquals("music_waveform.png", paramFilePreview("music.mp3", JSONObject(), graph))
        input.put("type", "audioSpectrum")
        assertEquals("music_spectrum.png", paramFilePreview("music.mp3", JSONObject(), graph))
        input.put("type", "frame").put("params", JSONObject().put("extract_mode", "range"))
        assertEquals("clip_frames", paramFilePreview("clip.mov", JSONObject(), graph))
        input.getJSONObject("params").put("extract_mode", "single").put("output_format", "jpg")
        assertEquals("clip.jpg", paramFilePreview("clip.mov", JSONObject().put("format", "mp4"), graph))
    }

    @Test fun cropRegionUnionIsBoundedAndPreservesVideoRegions() {
        val boxes = listOf(ParamRect(4, 9, 10, 10), ParamRect(75, 65, 40, 25))
        val out = saveCrop(JSONObject(), 100, 80, boxes, true)!!
        assertEquals(ParamRect(4, 9, 96, 71), ParamRect.read(out))
        assertEquals(ParamRect(75, 65, 25, 15), cropRegions(out).last())
        assertFalse(saveCrop(JSONObject(), 100, 80, boxes, false)!!.has("regions"))
        assertEquals(ParamRect(0, 0, 100, 80), cropResult(100, 80, emptyList(), true))
    }

    @Test fun cropRemovalTrimsOnlyTouchingEdgesAndRejectsEmptyResults() {
        assertEquals(ParamRect(10, 8, 90, 72), cropResult(100, 80,
            listOf(ParamRect(0, 0, 10, 80), ParamRect(0, 0, 100, 8)), true))
        assertNull(cropResult(100, 80, listOf(ParamRect(20, 20, 5, 5)), true))
        assertNull(cropResult(100, 80, listOf(ParamRect(0, 0, 100, 80)), true))
        assertNull(cropResult(0, 40, emptyList(), false))
    }
}
