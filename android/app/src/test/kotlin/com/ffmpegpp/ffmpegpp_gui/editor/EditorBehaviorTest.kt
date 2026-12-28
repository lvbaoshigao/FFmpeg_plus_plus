package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class EditorBehaviorTest {
    @Test fun gridDefaultsToDotsAndRoundsOnlyWhenRequested() {
        assertEquals("dots", JSONObject().nodeGridStyle())
        assertEquals("dots", JSONObject().put("nodeGridStyle", "unknown").nodeGridStyle())
        val anchor = Offset(10.25f, -9.75f)
        val raw = Offset(23.5f, -17.75f)
        assertEquals(raw, editorDragDelta(anchor, raw, false))
        assertEquals(Offset(40f, -40f), anchor + editorDragDelta(anchor, raw, true))
        assertEquals(raw, editorDragDelta(null, raw, true))
    }

    @Test fun resizingRefitsTheGraphUnlessTheCameraWasAdjustedManually() {
        val view = EditorViewport()
        val graph = EditorGraph.open(JSONObject(), "video")
        view.resize(Size(350f, 620f), graph)
        val initial = view.zoom
        view.resize(Size(780f, 300f), graph)
        assertTrue(view.zoom > initial)
        view.transform(view.center, 1.25f)
        view.moveBy(Offset(50f, 40f))
        val scale = view.zoom
        val anchor = view.world(view.center)
        view.resize(Size(370f, 300f), graph)
        assertEquals(scale, view.zoom, .001f)
        assertTrue((anchor - view.world(view.center)).getDistance() < .01f)
        view.fit(graph)
        view.resize(Size.Zero, graph)
        view.resize(Size(350f, 620f), graph)
        assertEquals(initial, view.zoom, .001f)
    }

    @Test fun customKeysOverrideDefaultsAndRespectClearedBindings() {
        val config = JSONObject().put("canvas_undo", JSONArray(listOf("Meta", "alt", "F2")))
            .put("canvas_delete_selected", JSONArray()).put("canvas_probe_mode", JSONArray(listOf("Ctrl", "P")))
        assertEquals("canvas_undo", editorAction(config, setOf("ALT", "META", "F2")))
        assertNull(editorAction(config, setOf("CONTROL", "Z")))
        assertNull(editorAction(config, setOf("CONTROL", "SHIFT", "P")))
        assertNull(editorAction(config, setOf("FORWARD_DEL")))
        assertEquals("canvas_probe_mode", editorAction(config, setOf("CONTROL", "P")))
        assertEquals("canvas_redo", editorAction(config, setOf("CONTROL", "SHIFT", "Z")))
        assertEquals("canvas_copy", editorAction(null, setOf("CONTROL", "C")))
        assertNull(editorAction(JSONObject().put("canvas_redo", JSONArray()), setOf("CONTROL", "Y")))
    }

    @Test fun hiddenLogicExcludesGatesAndCollapsedChildrenButKeepsMedia() {
        val graph = EditorGraph.open(JSONObject(), "video")
        val gate = graph.add("start", JSONObject(), 20f, 20f, "not")
        val op = graph.add("clip", JSONObject(), 80f, 40f)
        graph.block(graph.addBlock("group", setOf(op.editorId)))!!.editorParams.put("collapsed", true)
        assertEquals(setOf(op.editorId), graph.hiddenIds(false))
        assertEquals(setOf(op.editorId, gate.editorId), graph.hiddenIds(true))
        assertEquals(4, graph.nodes.size)
    }

    @Test fun probeReadsSignalsAndMediaWithoutModifyingConnections() {
        val graph = EditorGraph.open(JSONObject(), "audio")
        val output = graph.nodes.last()
        val zero = graph.add("start", JSONObject(), 0f, 0f, "const0")
        val and = graph.add("start", JSONObject(), 40f, 40f, "and")
        val ports = EditorPorts()
        graph.connect(zero.editorId, and.editorId, "control", ports)
        assertEquals("0, ?", graph.probeValue(WireEnd(and.editorId, EditorPort.Enable), ports))
        assertEquals("0", graph.probeValue(WireEnd(zero.editorId, EditorPort.Status), ports))
        assertEquals("audio", graph.probeValue(WireEnd(output.editorId, EditorPort.In), ports))
        assertEquals("1", graph.probeValue(WireEnd(output.editorId, EditorPort.Enable), ports))
        assertEquals(2, graph.edges.size)
    }

    @Test fun settingsClampControlSizesAndDraftInterval() {
        val settings = JSONObject().put("editorZoomScale", 8).put("editorToolbarScale", 0)
        assertEquals(1.6f, settings.editorScale("editorZoomScale"), .001f)
        assertEquals(.5f, settings.editorScale("editorToolbarScale"), .001f)
        assertEquals(30000L, settings.editorDraftInterval())
        assertEquals(120000L, settings.put("autosaveIntervalSec", 120).editorDraftInterval())
        assertEquals(10000L, settings.put("autosaveIntervalSec", -1).editorDraftInterval())
    }
}
