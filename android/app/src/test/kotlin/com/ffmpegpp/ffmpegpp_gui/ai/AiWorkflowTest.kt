package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import javax.crypto.KeyGenerator

class AiWorkflowTest {
    private val chat = AiModel("demo")
    private val profile = AiProfile(name = "Example", models = listOf(chat))
    private fun decode(api: AiProtocol, content: String) = AiDecoder(api).decode(content.trimIndent().reader().buffered())
    private fun graph() = JSONObject("""{"nodes":[{"id":"one","type":"start","params":{"file_media_type":"video"}},{"id":"two","type":"output"}],"connections":[{"id":"line","from":"one","to":"two"}],"custom":"preserve"}""")

    @Test fun profilesPreserveCustomEndpointsAndQueries() {
        val legacy = profile.copy(base = "https://example.com/proxy/v1/chat/completions?version=1", path = "")
        val converted = legacy.changeProtocol(AiProtocol.Responses)
        assertEquals("https://example.com/proxy/v1/responses?version=1", converted.endpoint)
        assertEquals("https://example.com/proxy/v1/models?version=1", converted.discovery())
        val custom = profile.copy(base = "https://example.com/prefix", path = "gateway/run").changeProtocol(AiProtocol.Messages)
        assertEquals("https://example.com/prefix/gateway/run", custom.endpoint)
        assertEquals("https://example.com/prefix/v1/models", custom.discovery())
        assertTrue(runCatching { profile.copy(base = "http://example.com/v1").check(false) }.isFailure)
        assertTrue(runCatching { profile.copy(path = "//unrelated.example").check(false) }.isFailure)
        assertTrue(runCatching { profile.copy(path = "https://unrelated.example").check(false) }.isFailure)
        profile.copy(base = "http://127.0.0.1:11434/v1").check(false)
    }

    @Test fun modelOverridesAreOptionalAndDisabledIdsNeverWin() {
        val entry = AiModel("vision", "Photos", capabilities = listOf("vision", "tools"), context = 8192, maxTokens = 3000, temperature = .0, topP = .7)
        val selected = profile.copy(models = listOf(chat.copy(enabled = false), entry), model = chat.id)
        val parsed = AiProfile.read(selected.publicJson())
        assertEquals(entry, parsed.active)
        assertTrue(parsed.active!!.vision)
        assertTrue(runCatching { parsed.copy(models = listOf(entry.copy(maxTokens = 8292))).check(false) }.isFailure)
        val legacy = AiProfile.read(JSONObject().put("model", "custom-id"))
        assertEquals("custom-id", legacy.active?.id)
        val body = aiPayload(selected, entry, "sys", listOf(AiTurn("user", "hi")), emptyList(), 3000)
        assertEquals(.7, body.getDouble("top_p"), .0001)
        assertEquals(.0, body.getDouble("temperature"), .0001)
        assertTrue(adjustAiRequest(body, "Unsupported parameter: temperature"))
        assertFalse(body.has("temperature"))
        assertTrue(adjustAiRequest(body, "max_tokens is not supported, use max_completion_tokens"))
        assertEquals(3000, body.getInt("max_completion_tokens"))
        assertFalse(adjustAiRequest(body, "Authentication failed"))
    }

    @Test fun modelDiscoveryNeverAddsInventedOptions() {
        assertEquals(listOf("a", "z"), aiModelIds("""{"data":[{"id":" z "},{"id":"a"},{"id":"z"},{"id":3},{}]}"""))
        assertTrue(runCatching { aiModelIds("{}") }.isFailure)
    }

    @Test fun authRotatesAndCustomHeadersOverrideCaseInsensitively() {
        val auth = AiCredentials("single", listOf("a", "", "b"), "authorization: custom\nX-Api: a:b")
        assertEquals("b", auth.chosen(true, 3))
        assertEquals("single", auth.chosen(false, 0))
        assertEquals("custom", auth.requestHeaders(profile, 1, false)["Authorization"])
        val anth = auth.requestHeaders(profile.copy(protocol = AiProtocol.Messages, multi = true), 1, false)
        assertEquals("b", anth["x-api-key"])
        assertEquals("2023-06-01", anth["anthropic-version"])
        assertTrue(runCatching { AiCredentials(headers = "A: b\na: c").requestHeaders(profile, 0, false) }.isFailure)
    }

    @Test fun credentialBoxBindsProfileAndOriginAndExcludesPlaintext() {
        val secret = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        val original = profile.copy(path = "/messages?secret=private-query")
        val credentials = AiCredentials("private-main", listOf("private-1", "private-2"), "X-Custom: private-header")
        val protected = AiVault.seal(original, credentials) { secret }
        val encoded = protected.publicJson().toString()
        assertFalse(encoded.contains("private-"))
        val (copy, auth) = AiVault.open(AiProfile.read(JSONObject(encoded))) { secret }
        assertEquals(original.endpoint, copy.endpoint)
        assertEquals(credentials.headers, auth.headers)
        assertEquals(credentials.keys, auth.keys)
        assertEquals(credentials.key, auth.key)
        assertTrue(runCatching { AiVault.open(protected.copy(base = "https://elsewhere.example")) { secret } }.isFailure)
        assertTrue(runCatching { AiVault.open(protected.copy(id = "other")) { secret } }.isFailure)
    }

    @Test fun chatSseMergesCallsAndRejectsInterruptedTools() {
        val fragments = """
            data: {"choices":[{"delta":{"content":"Hello","tool_calls":[{"index":0,"id":"abc","function":{"name":"pipeline_tool","arguments":"{\"action\":\"list_"}}]}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"nodes\"}"}}]}}]}
        """.trimIndent()
        assertTrue(runCatching { decode(AiProtocol.Chat, fragments) }.isFailure)
        val reply = decode(AiProtocol.Chat, "$fragments\n\ndata: [DONE]\n")
        assertEquals("Hello", reply.text)
        assertEquals("list_nodes", reply.calls.single().args.getString("action"))
        val limited = decode(AiProtocol.Chat, fragments + "\n\ndata: " + """{"choices":[{"finish_reason":"length"}]}""")
        assertTrue(limited.limited); assertTrue(limited.calls.isEmpty())
    }

    @Test fun messagesAndResponsesStreamsAlsoSupportCalls() {
        val anth = decode(AiProtocol.Messages, """
            event: message_start
            data: {"type":"message_start","message":{"usage":{"input_tokens":3}}}

            data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t","name":"pipeline_tool","input":{}}}

            data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"action\":\"list_nodes\"}"}}

            data: {"type":"message_delta","usage":{"output_tokens":2}}

            data: {"type":"message_stop"}
        """)
        assertEquals(5, anth.usage)
        assertEquals("list_nodes", anth.calls.single().args.getString("action"))
        val responses = decode(AiProtocol.Responses, """
            data: {"type":"response.output_text.delta","delta":"Done"}

            data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"text":"Done"}]},{"type":"function_call","call_id":"123","name":"pipeline_tool","arguments":"{}"}],"usage":{"total_tokens":81}}}
        """)
        assertEquals("Done", responses.text); assertEquals(81, responses.usage)
        assertEquals("123", responses.calls.single().id)
    }

    @Test fun nonStreamingResponsesAndVisionShapes() {
        val turn = AiTurn("user", "image", listOf(AiImage("image/png", "AAAA")))
        for ((api, type) in mapOf(AiProtocol.Messages to "image", AiProtocol.Chat to "image_url", AiProtocol.Responses to "input_image")) {
            val body = aiPayload(profile.copy(protocol = api), chat, "system", listOf(turn), listOf("list_nodes"), 128)
            val rows = body.getJSONArray(if (api == AiProtocol.Responses) "input" else "messages")
            assertEquals(type, rows.getJSONObject(rows.length() - 1).getJSONArray("content").getJSONObject(1).getString("type"))
        }
        assertEquals("yes", decode(AiProtocol.Chat, """{"choices":[{"message":{"content":"yes"}}]}""").text)
        assertEquals("yes", decode(AiProtocol.Messages, """{"type":"message","content":[{"type":"text","text":"yes"}]}""").text)
    }

    @Test fun permissionsRemainEnforcedInAutoAndAskModes() {
        val settings = JSONObject()
        assertEquals(AiDecision.Deny, aiDecision(settings, "add_node", "auto", emptySet()))
        assertEquals(AiDecision.Deny, aiDecision(settings, "probe_video", "ask", emptySet()))
        settings.put("aiWriteAccess", true)
        assertEquals(AiDecision.Confirm, aiDecision(settings, "add_node", "ask", emptySet()))
        assertEquals(AiDecision.Allow, aiDecision(settings, "undo", "ask", emptySet()))
        assertEquals(AiDecision.Deny, aiDecision(settings, "add_node", "auto", emptySet()))
        settings.put("aiAutoExecute", true)
        assertEquals(AiDecision.Allow, aiDecision(settings, "add_node", "auto", emptySet()))
        assertEquals(AiDecision.Deny, aiDecision(settings, "add_node", "auto", setOf("add_node")))
        assertEquals(AiDecision.Deny, aiDecision(settings, "ask_user", "auto", emptySet()))
        assertEquals(AiDecision.Deny, aiDecision(settings, "unknown", "auto", emptySet()))
    }

    @Test fun graphBatchResolvesReferencesAtomicallyAndPreservesMetadata() {
        val original = graph()
        val prior = original.toString()
        val ops = JSONArray("""[{"action":"add_node","arguments":["speed",100,20,{"speed":2}],"ref":"fast"},
            {"action":"disconnect_nodes","arguments":["line"]},
            {"action":"connect_nodes","arguments":["one","${'$'}fast"]},
            {"action":"connect_nodes","arguments":["${'$'}fast","two"]}]""")
        val change = AiGraphDraft(original, "video").batch(ops)
        assertEquals(3, change.graph.aiRows("nodes").size)
        assertEquals(2, change.graph.aiRows("connections").size)
        assertEquals("preserve", change.graph.getString("custom"))
        assertEquals(prior, original.toString())
        assertTrue(runCatching { AiGraphDraft(original, "video", setOf("connect_nodes")).batch(ops) }.isFailure)
        val invalid = ops.put(JSONObject("""{"action":"modify_node","arguments":["${'$'}fast",{"speed":-5}]}"""))
        assertTrue(runCatching { AiGraphDraft(original, "video").batch(invalid) }.isFailure)
        assertEquals(prior, original.toString())
    }

    @Test fun proposalRemapsLocalIdsAndRequiresExactBoundTargets() {
        val original = graph()
        val merge = aiProposal("[MODE:modify]\n```json\n" + """{"nodes":[{"id":"target","existing_id":"two","params":{"format":"mp4"}}],"connections":[]}""" + "\n```", "redo")!!
        val updated = AiGraphDraft(original, "video").propose(merge.graph, merge.mode)
        assertEquals("mp4", updated.graph.aiRows("nodes").last().editorParams.getString("format"))
        assertFalse(original.aiRows("nodes").last().has("params"))
        assertTrue(runCatching { AiGraphDraft(original, "video").propose(merge.graph, "append") }.isFailure)
        val copy = AiGraphDraft(original, "video").propose(graph(), "append")
        assertEquals(4, copy.graph.aiRows("nodes").map { it.editorId }.distinct().size)
        val invalid = graph().put("connections", JSONArray("""[{"from":"one","to":"absent"}]"""))
        assertTrue(runCatching { AiGraphDraft(original, "video").propose(invalid, "redo") }.isFailure)
    }

    @Test fun singleGraphToolsNormalizeCompactAndLegacyParametersBeforeStaging() {
        val original = graph()
        fun add(type: String, params: Any): JSONObject {
            val args = JSONArray().put(type).put(params)
            return AiGraphDraft(original, "video").single("add_node", args).graph.aiRows("nodes").last().editorParams
        }
        assertEquals(25.0, add("videoFrameRate", """{"fps":"25"}""").getDouble("fps"), 0.0)
        assertEquals("25", add("avProcess", JSONObject().put("fps", 25)).get("fps"))
        assertEquals(19, add("avProcess", "rate_mode=crf,crf=19").getInt("crf"))
        val subtitle = add("subtitle", "subtitle_file=intro,part 2=one.srt, font_size=18")
        assertEquals("intro,part 2=one.srt", subtitle.getString("subtitle_file"))
        assertEquals(18, subtitle.getInt("font_size"))
        val edit = AiGraphDraft(original, "video").single("modify_node", JSONArray().put("two").put("format=mp4").put("naming_value=007"))
        assertEquals("007", edit.graph.aiRows("nodes").last().editorParams.get("naming_value"))
        assertTrue(runCatching { add("speed", "speed=-1") }.isFailure)
        assertTrue(runCatching { add("speed", "{not json") }.isFailure)
        assertTrue(runCatching { AiGraphDraft(original, "video", setOf("add_gate")).single("add_gate", JSONArray().put("timer").put("{}")) }.isFailure)
        assertEquals(graph().toString(), original.toString())
    }

    @Test fun providerChangesPreferCurrentChatAndOnlyFallBackToUsableProfiles() {
        val other = profile.copy(id = "other")
        val embedding = profile.copy(id = "embed", models = listOf(AiModel("e", capabilities = listOf("embedding"))))
        assertEquals(other.id, defaultAiProfileId(listOf(profile, other), other.id))
        assertEquals(other.id, defaultAiProfileId(listOf(profile.copy(enabled = false), embedding, other), profile.id))
        assertEquals("", defaultAiProfileId(listOf(embedding), profile.id))
    }

    @Test fun onlyFilesPickedForThisSessionCanBeProbedByReturnedPath() {
        val picked = File("/files/ai_selected/example.mp4")
        val files = AiPickedFiles()
        assertNull(files.resolve(picked.path))
        files.add(picked)
        assertEquals(picked, files.resolve(picked.path))
        assertNull(files.resolve("/files/ai_selected/other.mp4"))
        files.clear()
        assertNull(files.resolve(picked.path))
    }

    @Test fun historyAndImagesAreBoundedAndExternalReferencesCannotBeRead() {
        val attachment = AiAttachment("pic", "/not-owned/image.png", 4, "image/png")
        val session = AiSession(messages = listOf(AiMessage("user", "one", listOf(attachment)), AiMessage("assistant", "two")), tokens = 204)
        val saved = AiSession.read(session.key, session.json())
        assertEquals(204, saved.tokens); assertEquals(attachment, saved.messages.first().files.single())
        assertNull(attachment.owned(File(".")))
        assertTrue(aiContext(File("."), saved.messages, true, 2048).first().images.isEmpty())
        assertTrue(aiContext(File("."), saved.messages, true, 1).isEmpty())
        assertEquals("image/jpeg", aiMime(byteArrayOf(-1, -40, -1)))
        assertEquals("application/octet-stream", aiMime(byteArrayOf(1)))
    }
}
