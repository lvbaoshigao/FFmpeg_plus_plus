package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDateTime

class EditorGraphTest {
    private val ports = EditorPorts()
    private fun graph() = EditorGraph.read(JSONObject())
    private fun EditorGraph.nodeOf(type: String, x: Float = 0f, y: Float = 0f): JSONObject =
        add(type, JSONObject(), x, y)
    private fun EditorGraph.gate(type: String) = add("start", JSONObject(), 0f, 0f, type)

    @Test fun firstEditStartsWithTypedSourceAndSinkWithoutMutatingProject() {
        val original = JSONObject().put("documentId", "template")
        val g = EditorGraph.open(original, "image")
        assertEquals(listOf("start", "output"), g.nodes.map { it.editorType })
        assertEquals("image", g.nodes.first().editorParams.getString("file_media_type"))
        assertEquals(g.nodes.last().editorId, g.edges.single().editorTo)
        assertEquals("template", g.document().getString("documentId"))
        assertFalse(original.has("nodes"))
    }

    @Test fun insertingBetweenNodesAdoptsMediaAndPreservesMetadata() {
        val g = EditorGraph.open(JSONObject(), "audio")
        val wire = g.edges.single().put("order", 4).put("opaque", JSONObject().put("locked", true))
        val op = g.nodeOf("mediaConvert", 280f)
        g.insert(wire.editorId, op, ports)
        assertEquals(2, g.edges.size)
        assertEquals("audio", op.editorParams.getString("media_type"))
        assertEquals(op.editorId, g.edge(wire.editorId)!!.editorFrom)
        assertEquals(4, g.edge(wire.editorId)!!.getInt("order"))
        assertTrue(g.edge(wire.editorId)!!.getJSONObject("opaque").getBoolean("locked"))
        assertTrue(g.node(wire.editorTo)!!.editorX > op.editorX + CardWidth)
    }

    @Test fun invalidInsertionDoesNotLeakPartialChangesIntoHistory() {
        val history = EditorHistory(EditorGraph.open(JSONObject(), "audio"))
        assertThrows(EditorProblem::class.java) {
            history.edit { insert(edges.first().editorId, nodeOf("videoFade"), ports) }
        }
        assertFalse(history.canUndo)
        assertEquals(1, history.current.edges.size)
        assertEquals(2, history.current.nodes.size)
    }

    @Test fun rejectsDuplicateMediaInputAndCyclesAcrossKinds() {
        val g = graph()
        val first = g.nodeOf("clip")
        val second = g.nodeOf("speed")
        val another = g.nodeOf("videoReverse")
        g.connect(first.editorId, second.editorId, "data", ports)
        assertThrows(EditorProblem::class.java) { g.connect(first.editorId, second.editorId, "data", ports) }
        assertThrows(EditorProblem::class.java) { g.connect(another.editorId, second.editorId, "data", ports) }
        assertThrows(EditorProblem::class.java) { g.connect(second.editorId, first.editorId, "control", ports) }
        assertThrows(EditorProblem::class.java) { g.connect(first.editorId, first.editorId, "data", ports) }
        assertEquals(1, g.edges.size)
    }

    @Test fun gateInputsAndSignalsMatchRuntime() {
        val g = graph()
        val one = g.gate("const1")
        val zero = g.gate("const0")
        val not = g.gate("not")
        val and = g.gate("and")
        val time = g.gate("timeTrigger")
        assertNull(editorSignal(g, and.editorId))
        g.connect(one.editorId, not.editorId, "control", ports)
        g.connect(not.editorId, and.editorId, "control", ports)
        g.connect(one.editorId, and.editorId, "control", ports)
        assertFalse(editorSignal(g, and.editorId)!!)
        assertThrows(EditorProblem::class.java) { g.connect(zero.editorId, not.editorId, "control", ports) }
        assertThrows(EditorProblem::class.java) { g.connect(zero.editorId, time.editorId, "control", ports) }
        assertThrows(EditorProblem::class.java) { g.connect(zero.editorId, g.nodeOf("start").editorId, "control", ports) }
        assertThrows(EditorProblem::class.java) { g.connect(and.editorId, g.nodeOf("output").editorId, "data", ports) }
    }

    @Test fun timeSignalHandlesMidnight() {
        val g = graph()
        val time = g.gate("timeTrigger")
        time.editorParams.put("tt_start", "22:30").put("tt_end", "06:00")
        val now = LocalDateTime.parse("2025-01-01T23:17")
        assertTrue(editorSignal(g, time.editorId, now)!!)
        assertTrue(editorSignal(g, time.editorId, now.plusHours(3))!!)
        assertFalse(editorSignal(g, time.editorId, now.plusHours(12))!!)
    }

    @Test fun missingPluginCannotUseSnapshotToAuthorizeConnection() {
        val g = graph()
        val snapshot = JSONObject().put("IsLogic", true).put("input_types", JSONArray(listOf("audio")))
            .put("output_type", "image").put("connection_rules", JSONObject().put("upstream", JSONObject()
                .put("deny", JSONArray().put(JSONObject().put("category", "source")))))
        val node = g.nodeOf("plugin")
        node.editorParams.put("_plugin", JSONObject().put("id", "test").put("node", "p").put("snapshot", snapshot))
        assertFalse(ports.canUse(node, EditorPort.In))
        val live = EditorPorts(mapOf("plugin:test/p" to snapshot))
        assertTrue(live.canUse(node, EditorPort.Enable))
        assertEquals(setOf("audio"), live.inputs(node))
        assertEquals("image", live.output(node))
        assertThrows(EditorProblem::class.java) { g.connect(g.nodeOf("start").editorId, node.editorId, "data", live) }
    }

    @Test fun copyPasteRemapsOnlyInternalLinksAndKnownBlockReferences() {
        val g = graph()
        val src = g.nodeOf("start")
        val a = g.nodeOf("videoFade")
        a.put("type_id", "0xffffffffffffffffffffffffffffffff")
        val b = g.nodeOf("speed")
        g.connect(src.editorId, a.editorId, "data", ports)
        g.connect(a.editorId, b.editorId, "data", ports)
        val pair = setOf(a.editorId, b.editorId)
        val block = g.block(g.addBlock("selectiveLoop", pair))!!
        block.editorParams.put("selections", JSONArray().put(JSONObject().put("nodeId", a.editorId)))
        block.put("opaque", a.editorId)
        val clip = g.selection(pair)
        a.editorParams.put("new", 1)
        val copies = g.paste(clip, 40f, 40f)
        val copiedBlock = g.blocks.last()
        assertEquals(3, g.edges.size)
        assertEquals(copies, copiedBlock.childIds.toSet())
        assertTrue(copiedBlock.editorParams.getJSONArray("selections").getJSONObject(0).getString("nodeId") in copies)
        assertEquals(a.editorId, copiedBlock.optString("opaque"))
        assertFalse(g.node(copies.first())!!.editorParams.has("new"))
        assertEquals(a.getString("type_id"), g.node(copies.first())!!.getString("type_id"))
        g.remove(setOf(a.editorId))
        assertEquals(0, block.editorParams.getJSONArray("selections").length())
        assertEquals(listOf(b.editorId), block.childIds)
        g.remove(setOf(b.editorId))
        assertEquals(listOf(copiedBlock), g.blocks)
        assertEquals(1, g.edges.size)
    }

    @Test fun blockSelectionExcludesSourcesAndOutputsAndPreventsOverlap() {
        val g = EditorGraph.open(JSONObject(), "video")
        val gate = g.gate("const0")
        assertThrows(EditorProblem::class.java) { g.addBlock("loop", g.nodes.map { it.editorId }.toSet()) }
        val op = g.nodeOf("clip")
        val id = g.addBlock("condition", g.nodes.map { it.editorId }.toSet())
        val block = g.block(id)!!
        assertEquals(listOf(op.editorId), block.childIds)
        assertEquals("mp4", block.editorParams.getString("condValue"))
        assertThrows(EditorProblem::class.java) { g.addBlock("loop", setOf(op.editorId)) }
        block.editorParams.put("collapsed", true)
        assertTrue(op.editorId in g.hidden)
        assertFalse(gate.editorId in g.hidden)
        val x = block.editorX
        g.move(setOf(op.editorId), 80f, -40f)
        assertEquals(x + 80f, block.editorX, .01f)
    }

    @Test fun multiDropUsesOriginalFramesAndUndoesPositionAndMembershipTogether() {
        val g = graph()
        val a = g.nodeOf("clip")
        val b = g.nodeOf("speed", 600f)
        val loop = g.addBlock("loop", setOf(a.editorId))
        val group = g.addBlock("group", setOf(b.editorId))
        val first = g.nodeOf("videoFade", 120f, 400f)
        val second = g.nodeOf("videoReverse", 600f, 400f)
        val outside = g.nodeOf("clip", 160f, 400f)
        val ids = setOf(first.editorId, second.editorId, outside.editorId)
        val history = EditorHistory(g)
        history.edit {
            // First center hits the right boundary. Expanding the loop early would also catch outside.
            assertEquals(mapOf(first.editorId to loop, second.editorId to group), dropNodes(ids, 0f, -400f))
        }
        val dropped = history.current
        assertEquals(listOf(a.editorId, first.editorId), dropped.block(loop)!!.childIds)
        assertEquals(listOf(b.editorId, second.editorId), dropped.block(group)!!.childIds)
        assertEquals(360f, dropped.block(loop)!!.editorFrame(true).width, .01f)
        assertTrue(ids.all { dropped.node(it)!!.editorY == 0f })
        history.undo()
        assertFalse(history.canUndo)
        assertEquals(listOf(a.editorId), history.current.block(loop)!!.childIds)
        assertEquals(listOf(b.editorId), history.current.block(group)!!.childIds)
        assertTrue(ids.all { history.current.node(it)!!.editorY == 400f })
        history.redo()
        assertSame(dropped, history.current)
    }

    @Test fun dropSkipsCollapsedBlocksAndUsesFirstExpandedMatchOnly() {
        val g = graph()
        val blocks = listOf("group", "selectiveLoop", "condition").map { type ->
            g.block(g.addBlock(type, setOf(g.nodeOf("speed").editorId)))!!
        }
        blocks.first().editorParams.put("collapsed", true)
        val id = g.nodeOf("clip", 400f).editorId
        // Land on the folded header, which lies within the two open blocks as well.
        val joined = g.dropNodes(setOf(id), -400f, -96f)
        assertEquals(mapOf(id to blocks[1].editorId), joined)
        assertEquals(listOf(blocks[1]), blocks.filter { id in it.childIds })
        assertFalse(id in g.hidden)
    }

    @Test fun dragKeepsExistingOwnersAndExcludesSourcesOutputsAndGates() {
        val g = graph()
        val owned = g.nodeOf("speed")
        val target = g.nodeOf("clip", 400f)
        val destination = g.addBlock("condition", setOf(target.editorId))
        val origin = g.addBlock("loop", setOf(owned.editorId))
        val selection = setOf(owned.editorId, g.nodeOf("start").editorId, g.nodeOf("output").editorId,
            g.gate("const0").editorId, g.add("clip", JSONObject(), 0f, 0f, "and").editorId)
        assertTrue(g.dropNodes(selection, 400f, 0f).isEmpty())
        assertEquals(listOf(owned.editorId), g.block(origin)!!.childIds)
        assertEquals(listOf(target.editorId), g.block(destination)!!.childIds)
        assertEquals(380f, g.block(origin)!!.editorX, .01f)
    }

    @Test fun automaticMovesAndSubThresholdDropsDoNotAdoptNodes() {
        val g = graph()
        val owner = g.nodeOf("speed")
        g.addBlock("loop", setOf(owner.editorId))
        val id = g.nodeOf("clip", 400f).editorId
        g.move(setOf(id), -400f, 0f)
        assertTrue(g.dropNodes(setOf(id), 0f, 0f).isEmpty())
        assertTrue(g.dropNodes(setOf(id), .3f, .3f).isEmpty())
        assertEquals(listOf(owner.editorId), g.blocks.single().childIds)
        assertEquals(setOf(id), g.dropNodes(setOf(id), .5f, 0f).keys)
    }

    @Test fun layoutAndDistributionKeepConnectedNodesInOrder() {
        val g = graph()
        val nodes = List(3) { g.nodeOf("clip") }
        nodes.zipWithNext().forEach { (a, b) -> g.connect(a.editorId, b.editorId, "data", ports) }
        g.arrange()
        assertTrue(nodes.zipWithNext().all { (a, b) -> a.editorX + CardWidth < b.editorX })
        val ids = nodes.map { it.editorId }.toSet()
        g.move(setOf(nodes.last().editorId), 0f, 240f)
        g.align(ids, "y", "space")
        assertEquals(120f, nodes[1].editorY, .01f)
        g.align(ids, "y", "center")
        assertTrue(nodes.all { it.editorY == 120f })
    }

    @Test fun undoRedoRestoresNestedParametersAndClearsAbandonedFuture() {
        val g = graph()
        val id = g.nodeOf("mediaScale").editorId
        g.node(id)!!.editorParams.put("nested", JSONObject().put("x", 1))
        val history = EditorHistory(g, 2)
        history.edit { node(id)!!.editorParams.getJSONObject("nested").put("x", 2) }
        history.undo()
        assertEquals(1, history.current.node(id)!!.editorParams.getJSONObject("nested").getInt("x"))
        history.redo()
        assertEquals(2, history.current.node(id)!!.editorParams.getJSONObject("nested").getInt("x"))
        history.undo()
        history.edit { remove(setOf(id)) }
        assertFalse(history.canRedo)
        assertTrue(history.current.nodes.isEmpty())
    }

    @Test fun rangesClampAndDraftKeysSeparateDocumentTypes() {
        val range = JSONObject().put("countMode", "range").put("from", 3).put("to", 10).put("step", 2)
        assertEquals(4, range.editorCount())
        assertEquals(10000, range.put("to", Int.MAX_VALUE).editorCount())
        val item = MediaItem("one", "/path/example.mp4", "example.mp4", "video")
        assertEquals(editorDraftKey(item, false, false), editorDraftKey(item.copy(id = "two"), false, false))
        assertNotEquals(editorDraftKey(item, true, false), editorDraftKey(item, false, true))
    }
}
