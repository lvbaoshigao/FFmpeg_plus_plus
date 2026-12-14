package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class LibraryPresetTest {
    @get:Rule val temp = TemporaryFolder()
    private val directory get() = temp.root
    private val pipe = QuickPipeline(nodeCatalog())
    private fun old(items: String) = LibraryPreset.quick(JSONObject("{\"items\":$items}"))
    private fun steps(kind: String, vararg nodes: JSONObject) = LibraryPreset.quick(
        LibraryPreset.emptyQuick("test", kind).data.put("nodes", JSONArray(nodes.toList())))
    private fun codec(request: suspend (String, JSONObject) -> JSONObject) = PresetExchange(directory,
        nodeCatalog().mapTo(hashSetOf()) { it.type }, request)
    private fun reply(data: JSONObject, ok: Boolean = true) = JSONObject().put("success", ok).put("data", data)

    @Test fun inferenceAliasesAndConflictNames() {
        assertEquals("audio", old("""[{"key":"sample_rate"}]""").kind)
        assertEquals("image", old("""[{"key":"compress","params":{"quality":80}}]""").kind)
        assertEquals("video", old("""[{"key":"bitrate"}]""").kind)
        assertEquals("audio", LibraryPreset.quick(JSONObject("""{"file_type":" MUSIC ","nodes":[]}""")).kind)
        assertEquals("image", LibraryPreset.quick(JSONObject("""{"file_type":1,"items":[]}""")).kind)
        assertEquals("Lesson (3)", uniquePresetName(" Lesson ", listOf("lesson", "Lesson (2)")))
        assertThrows(IllegalArgumentException::class.java) { LibraryPreset.quick(JSONObject("""{"file_type":"pdf","items":[]}""")) }
    }

    @Test fun nullLegacyNodesStillUseItemsButAnEmptyListDoesNot() {
        val data = JSONObject("""{"nodes":null,"items":[{"key":"sample_rate","params":{"rate":44100}}]}""")
        val entry = LibraryPreset.quick(data)
        assertEquals("audio", entry.kind)
        assertEquals("audioQuality", pipe.graph(entry).presetObjects("nodes")[1].editorType)
        val empty = LibraryPreset.quick(entry.data.presetCopy().put("nodes", JSONArray()))
        assertThrows(IllegalArgumentException::class.java) { pipe.graph(empty) }
        val modern = LibraryPreset.quick(JSONObject("""{"items":null,"nodes":[{"id":"a","type":"speed","params":null}]}"""))
        assertEquals("speed", pipe.graph(modern).presetObjects("nodes")[1].editorType)
    }

    @Test fun duplicateAndApplyRemapReferencesWithoutChangingOpaqueFields() {
        val graph = pipe.graph(steps("video", quickNode("speed", JSONObject())))
            .put("documentId", "original")
        val originalId = graph.presetObjects("nodes")[1].editorId
        val template = LibraryPreset.fromGraph("demo", graph)
        val applied = pipe.prepare(template, "video")
        assertNotEquals("original", applied.getString("documentId"))
        assertNotEquals(originalId, applied.presetObjects("nodes")[1].editorId)
        assertEquals(originalId, template.graph.presetObjects("nodes")[1].editorId)
        graph.put("logicBlocks", JSONArray().put(JSONObject("""{"id":"b","type":"selectiveLoop",
            "childNodeIds":["$originalId"],"params":{"selections":[{"nodeId":"$originalId"}],"opaque":"$originalId"}}""")))
        val copy = LibraryPreset.fromGraph("demo", graph).changed(asCopy = true).graph
        val freshId = copy.presetObjects("nodes")[1].editorId
        val block = copy.presetObjects("logicBlocks").single()
        assertNotEquals(originalId, freshId)
        assertNotEquals("b", block.editorId)
        assertEquals(freshId, block.childIds.single())
        assertEquals(freshId, block.editorParams.presetObjects("selections").single().getString("nodeId"))
        assertEquals(originalId, block.editorParams.getString("opaque"))
        assertEquals(freshId, copy.presetObjects("connections").first().editorTo)
        assertEquals(freshId, copy.presetObjects("connections").last().editorFrom)
        val edges = template.graph.presetObjects("connections")
        edges.last().put("id", edges.first().editorId)
        assertThrows(IllegalArgumentException::class.java) { pipe.prepare(template, "video") }
    }

    @Test fun oldLibraryAcceptsUninitializedGraphsAndPreservesReadOnlyExtensions() {
        val file = File(directory, "ffmpegpp_gui/config_library.json")
        file.parentFile!!.mkdirs()
        file.writeText("""[{"id":"empty","name":"Old"},{"id":"ro","format":"v3","graph":{"_fppx3_read_only":true}}]""")
        val entries = PresetFiles(directory).load().entries.associateBy { it.id }
        assertEquals(0, entries.getValue("empty").count)
        assertFalse(entries.getValue("empty").editable)
        assertThrows(IllegalArgumentException::class.java) { entries.getValue("ro").changed(convert = true) }
    }

    @Test fun legacyVideoPreservesSubtitlesFiltersAndHardwareBitrate() {
        val graph = pipe.graph(old("""[
            {"key":"compress","params":{"codec":"hevc"}},
            {"key":"crop","params":{"w":400,"h":240,"x":4}},
            {"key":"rotate","params":{"angle":-90}},
            {"key":"subtitle","params":{"subtitle_path":"movie.srt"}},
            {"key":"bitrate","params":{"bitrate":"1.25 Mbps"}}
        ]"""))
        val nodes = graph.presetObjects("nodes")
        assertEquals(listOf("start", "subtitle", "avProcess", "output"), nodes.map { it.editorType })
        val av = nodes[2].editorParams
        assertEquals("hevc_mediacodec", av.getString("video_codec"))
        assertEquals(1250, av.getInt("video_bitrate"))
        assertEquals("crop=400:240:4:0", av.getJSONArray("vf_filters").getString(0))
        assertEquals("transpose=2", av.getJSONArray("vf_filters").getString(1))
    }

    @Test fun legacyVideoPreservesWebmCodecsAndExplicitUnavailableOptions() {
        for (codec in listOf("vp9", "vp8", "av1", "libsvtav1")) {
            val entry = old("""[{"key":"compress","params":{"codec":"$codec"}},
                {"key":"convert_format","params":{"format":"webm"}}]""")
            val draft = legacyQuickDraft(entry)
            val nodes = pipe.graph(draft.config).presetObjects("nodes")
            val av = nodes[1].editorParams
            assertEquals(if (codec == "libsvtav1") codec else codec + "_mediacodec", av.getString("video_codec"))
            assertEquals("auto", av.getString("audio_codec"))
            assertEquals("webm", nodes.last().editorParams.getString("format"))
            assertFalse(entry.data.has("output_params"))
        }
        val implicit = legacyQuickDraft(old("""[{"key":"compress"}]""")).config
        assertEquals("auto", implicit.data.presetObjects("nodes").single().editorParams.getString("video_codec"))
    }

    @Test fun legacyImageAudioAndSkippedOperations() {
        val picture = pipe.graph(old("""[{"key":"resize","params":{"w":120}},
            {"key":"convert_format","params":{"format":"jpeg"}},{"key":"compress","params":{"quality":135}}]"""))
        val convert = picture.presetObjects("nodes")[2].editorParams
        assertEquals("jpg", convert.getString("output_format"))
        assertEquals(100, convert.getInt("quality"))
        val sound = pipe.graph(old("""[{"key":"sample_rate","params":{"rate":44100}},
            {"key":"convert_format","params":{"format":"ogg"}}]"""))
        assertEquals("44100", sound.presetObjects("nodes")[1].editorParams.getString("sample_rate"))
        assertEquals("libopus", sound.presetObjects("nodes")[2].editorParams.getString("audio_codec"))
        val invalid = old("""[{"key":"compress"},{"key":"watermark"},{"key":"compress"}]""")
        assertEquals(2, legacyQuickDraft(invalid).notes.size)
        assertThrows(IllegalArgumentException::class.java) { pipe.graph(invalid) }
    }

    @Test fun orderedGraphRoundTripKeepsDuplicateTypesNestedDataAndExtensions() {
        val first = quickNode("extractAudio", JSONObject())
        val second = quickNode("audioVolume", JSONObject().put("volume_db", 4))
        val third = quickNode("audioVolume", JSONObject().put("volume_db", -2))
        val graph = pipe.graph(steps("video", first, second, third)).put("extension", 17)
        val ordered = graph.presetObjects("nodes")
        ordered.last().editorParams.put("output_dir", "target")
        ordered.first().editorParams.put("filepath", "template.mkv")
        graph.put("nodes", JSONArray(ordered.reversed()))
        val restored = pipe.restore(graph, "video", "sample")
        assertEquals(listOf(first, second, third).map { it.editorId }, restored.data.presetObjects("nodes").map { it.editorId })
        val rebuilt = pipe.graph(restored, graph)
        assertEquals(17, rebuilt.getInt("extension"))
        assertEquals("target", rebuilt.presetObjects("nodes").last().editorParams.getString("output_dir"))
        val applied = pipe.prepare(LibraryPreset.fromGraph("template", graph), "video")
        assertFalse(applied.presetObjects("nodes").last().editorParams.has("filepath"))
        assertTrue(ordered.first().editorParams.has("filepath"))
        assertThrows(IllegalArgumentException::class.java) { pipe.prepare(restored, "audio") }
    }

    @Test fun branchesGatesNamedPortsInvalidCropAndFrameFoldersAreRejected() {
        val graph = pipe.graph(steps("video", quickNode("speed", JSONObject())))
        val edge = graph.presetObjects("connections").first()
        edge.put("fromPort", "special")
        assertThrows(IllegalArgumentException::class.java) { pipe.restore(graph, "video", "demo") }
        edge.remove("fromPort")
        graph.put("logicBlocks", JSONArray().put(JSONObject()))
        assertThrows(IllegalArgumentException::class.java) { pipe.restore(graph, "video", "demo") }
        graph.remove("logicBlocks")
        graph.getJSONArray("connections").put(edge.presetCopy())
        assertThrows(IllegalArgumentException::class.java) { pipe.restore(graph, "video", "demo") }
        val crop = quickNode("mediaCrop", JSONObject().put("media_type", "video"))
        assertThrows(IllegalArgumentException::class.java) { pipe.graph(steps("video", crop)) }
        val frame = quickNode("frame", JSONObject().put("extract_mode", "all"))
        assertEquals(listOf("imageToVideo"), pipe.candidates("video", listOf(frame)).map { it.first.type })
        assertThrows(IllegalArgumentException::class.java) { pipe.graph(steps("video", frame, quickNode("imageConvert", JSONObject()))) }
    }

    @Test fun pickerFollowsMediaAndEnabledPluginRestrictions() {
        val audio = pipe.candidates("video", listOf(quickNode("extractAudio", JSONObject())))
        assertTrue(audio.any { it.first.type == "audioWaveform" })
        assertFalse(audio.any { it.first.type in setOf("avProcess", "mediaCrop", "audioConvert", "imageToVideo") })
        assertEquals("audio", audio.first { it.first.type == "mediaConvert" }.second.editorParams.getString("media_type"))
        val def = JSONObject("""{"input_types":["audio"],"output_type":"audio","IO":{"inputs":1,"outputs":1},
            "connection_rules":{"upstream":{"deny":[{"builtin_type":"extractAudio"}]}}}""")
        val params = JSONObject().put("_plugin", JSONObject().put("id", "unit.test").put("node", "fx")
            .put("schema_version", 1).put("snapshot", def)).put("values", JSONObject())
        val connected = QuickPipeline(nodeCatalog() + NodeSpec("plugin", "效果", "FX", params))
        assertTrue(connected.candidates("audio", emptyList()).any { it.first.type == "plugin" })
        assertFalse(connected.candidates("video", listOf(quickNode("extractAudio", JSONObject()))).any { it.first.type == "plugin" })
        val plugin = steps("audio", quickNode("plugin", params))
        assertEquals(3, connected.graph(plugin).getJSONArray("nodes").length())
        assertThrows(IllegalArgumentException::class.java) { pipe.graph(plugin) }
    }

    @Test fun fileStoragePreservesDamagedRowsAndRejectsConcurrentChanges() {
        val file = File(directory, "ffmpegpp_gui/config_library.json")
        file.parentFile!!.mkdirs()
        file.writeText("""[{"id":"a","format":"legacy","graph":{},"unknown":1},false,{"graph":"broken"}]""")
        val store = PresetFiles(directory)
        val loaded = store.load()
        assertEquals(2, loaded.damaged)
        val original = loaded.entries.single()
        assertFalse(original.editable)
        val copy = original.changed(asCopy = true, convert = true)
        store.commit(null, copy)
        assertEquals(1, copy.data.getInt("unknown"))
        assertFalse(JSONArray(file.readText()).getBoolean(1))
        file.writeText("[]")
        assertThrows(IllegalStateException::class.java) { store.commit(copy, null) }
        assertEquals("[]", file.readText())
    }

    @Test fun quickFilenameControlsIdentityAndStaleChangesNeverOverwriteIt() {
        val source = File(directory, "quick_configs/abc.fppq.json")
        source.parentFile!!.mkdirs()
        source.writeText("""{"id":"../other","items":[],"name":"batch"}""")
        val storage = PresetFiles(directory)
        val entry = storage.load().entries.single()
        assertEquals("abc", entry.id)
        val changed = entry.changed("new name")
        storage.commit(entry, changed)
        assertEquals("new name", (source.readPresetJson() as JSONObject).getString("name"))
        source.writeText("{}")
        assertThrows(IllegalStateException::class.java) { storage.commit(changed, null) }
    }

    @Test fun quickPlainJsonIsStrictAndGeneratesNewIds() = runBlocking {
        val adapter = codec { _, _ -> error("Plain JSON needs no native request") }
        val file = File(directory, "steps.json")
        val entry = old("""[{"key":"watermark","enabled":false}]""")
        adapter.encode(file, entry, PresetFormat.JSON, "", 2)
        val result = (adapter.decode(file, file.name) as PresetImport.Preview).entry
        assertNotEquals(result.id, entry.id)
        assertFalse(result.data.getJSONArray("items").getJSONObject(0).getBoolean("enabled"))
        file.writeText("""{"items":[{"key":"compress"},null]}""")
        assertTrue(runCatching { adapter.decode(file, file.name) }.isFailure)
    }

    @Test fun encryptedQuickJsonUsesAuthenticatedNativePayloadAndCleansTemporaryFiles() = runBlocking {
        var wrapped: JSONArray? = null
        val adapter = codec { action, params ->
            val binary = File(params.getString("path"))
            if (action == "fppx2_export") {
                assertEquals(2, params.getInt("mode"))
                assertEquals(3, params.getInt("format_version"))
                assertEquals(1, params.getInt("encrypt_algo"))
                assertTrue(params.getBoolean("encrypted"))
                wrapped = params.getJSONArray("quick_items")
                binary.writeText("native payload")
                reply(JSONObject().put("format_version", 3))
            } else {
                assertEquals("fppx_import", action)
                assertEquals("native payload", binary.readText())
                if (params.getString("password").isEmpty()) reply(JSONObject().put("need_password", true), false)
                else reply(JSONObject().put("mode", 2).put("encrypted", true).put("quick_items", wrapped))
            }
        }
        val file = File(directory, "steps.json")
        adapter.encode(file, steps("audio", quickNode("audioNormalize", JSONObject())), PresetFormat.JSON, "secret", 1)
        assertFalse(file.readText().contains("secret"))
        assertEquals(PresetImport.Password, adapter.decode(file, file.name))
        val preview = adapter.decode(file, file.name, "secret") as PresetImport.Preview
        assertEquals("audio", preview.entry.kind)
        assertEquals(listOf(file), directory.listFiles()!!.toList())
    }

    @Test fun graphExchangeKeepsDocumentMetadataButRegeneratesLocalIdentity() = runBlocking {
        val file = File(directory, "node.json")
        val template = LibraryPreset.fromGraph("Lesson", EditorGraph.open(JSONObject(), "video").document())
        template.data.put("otherField", JSONObject().put("value", 219))
        val adapter = codec { _, _ -> error("Graph JSON needs no native request") }
        adapter.encode(file, template, PresetFormat.JSON, "", 2)
        val loaded = (adapter.decode(file, file.name) as PresetImport.Preview).entry
        assertNotEquals(template.id, loaded.id)
        assertEquals(219, loaded.data.getJSONObject("otherField").getInt("value"))
        assertEquals(1, loaded.graph.getJSONArray("connections").length())
    }

    @Test fun v2AndLegacyUseDifferentNativeContracts() = runBlocking {
        val file = File(directory, "graph.fppx")
        val entry = LibraryPreset.fromGraph("Movie", EditorGraph.open(JSONObject(), "video").document())
        val requests = mutableListOf<Pair<String, JSONObject>>()
        val adapter = codec { action, params ->
            requests.add(action to params)
            reply(JSONObject().put("warnings", JSONArray().put("note")))
        }
        assertEquals(listOf("note"), adapter.encode(file, entry, PresetFormat.V2, "test", 2))
        adapter.encode(file, entry, PresetFormat.LEGACY, "", 2)
        assertEquals("fppx2_export", requests.first().first)
        assertEquals(2, requests.first().second.getInt("format_version"))
        assertEquals(1, requests.first().second.getInt("mode"))
        assertTrue(requests.first().second.getBoolean("encrypted"))
        assertEquals("fppx_legacy_export", requests.last().first)
        assertFalse(requests.last().second.has("password"))
        assertTrue(runCatching { adapter.encode(file, entry, PresetFormat.LEGACY, "secret", 2) }.isFailure)
    }

    @Test fun forcedLegacyImportReadOnlyAndMissingV3Confirmation() = runBlocking {
        val file = File(directory, "import.fppx")
        var data = JSONObject().put("unknown_type_ids", JSONArray().put("0xAB"))
        val adapter = codec { _, params ->
            if (params.optBoolean("force")) data.put("graph", JSONObject())
            reply(data)
        }
        assertTrue(adapter.decode(file, file.name) is PresetImport.Unknown)
        assertFalse((adapter.decode(file, file.name, force = true) as PresetImport.Preview).entry.editable)
        data.put("read_only", true)
        assertTrue(runCatching { adapter.decode(file, file.name) }.isFailure)
        data = JSONObject().put("mode", 2).put("format_version", 3)
            .put("quick_items", JSONArray("""[{"key":"compress","params":{"unsupported":true}}]"""))
        assertTrue(runCatching { adapter.decode(file, file.name) }.isFailure)
        data = JSONObject()
        assertTrue(runCatching { adapter.encode(file, LibraryPreset.fromGraph("name", JSONObject()), PresetFormat.V3, "", 2) }.isFailure)
    }
}
