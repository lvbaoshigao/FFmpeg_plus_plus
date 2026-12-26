package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test

class ProjectStoreTest {
    private val files = (1..3).map { index ->
        MediaItem("file$index", "/local/$index.mov", "$index.mov", "video",
            JSONObject().put("duration", 5), JSONObject().put("original", true))
    }

    @Test fun projectRestoreRejectsCorruptRowsAndAmbiguousMediaIdsBeforeAutosave() {
        assertEquals(emptyList<MediaItem>(), restoredProject(JSONArray()))
        val saved = JSONArray(files.map { it.toJson() })
        assertEquals(files.map { it.id }, restoredProject(saved).map { it.id })
        for (bad in listOf(JSONObject.NULL, "invalid", files.first().toJson(), files.first().toJson().put("id", " "))) {
            assertThrows(IllegalArgumentException::class.java) { restoredProject(JSONArray(saved.toString()).put(bad)) }
        }
    }

    @Test fun unreadableProjectIsolatesContainersWhileSavingUnrelatedSettings() {
        val original = ProjectContainer("archive", "Original", listOf("file2", "file1")).toJson()
            .put("extension", "preserved")
        val loaded = JSONObject().put("language", "zh").put("projectContainers", JSONArray().put(original))
        val encode = prepareSettingsEncoder(loaded, projectReadable = false)
        assertFalse(loaded.has("projectContainers"))
        val temporary = ProjectContainer("session", "Temporary", listOf("file3"))
        val edited = loaded.copyJson().put("language", "en").put("projectContainers", JSONArray().put(temporary.toJson()))
        val saved = JSONObject(encode(edited))
        assertEquals("en", saved.getString("language"))
        assertEquals(listOf("file2", "file1"), projectContainers(saved).single().ids)
        assertEquals("preserved", saved.getJSONArray("projectContainers").getJSONObject(0).getString("extension"))
        assertEquals("session", projectContainers(edited).single().id)
    }

    @Test fun unreadableProjectRetainsMissingAndExplicitNullContainerKeys() {
        val edited = JSONObject().put("projectContainers", JSONArray()).put("language", "en")
        val missing = prepareSettingsEncoder(JSONObject(), projectReadable = false)
        assertFalse(JSONObject(missing(edited)).has("projectContainers"))
        val explicitNull = prepareSettingsEncoder(JSONObject().put("projectContainers", JSONObject.NULL), projectReadable = false)
        assertEquals(JSONObject.NULL, JSONObject(explicitNull(edited)).get("projectContainers"))
    }

    @Test fun readableProjectSavesEditedContainers() {
        val loaded = JSONObject().put("projectContainers", JSONArray().put(ProjectContainer("a", "Original").toJson()))
        val encode = prepareSettingsEncoder(loaded, projectReadable = true)
        assertEquals("a", projectContainers(loaded).single().id)
        val edited = JSONObject().put("projectContainers", JSONArray().put(ProjectContainer("b", "Edited").toJson()))
        assertEquals("b", projectContainers(JSONObject(encode(edited))).single().id)
    }

    @Test fun cleanupProtectsSecondaryInputsEvenAfterRemovingTheirProjectRows() {
        val item = files.first().copy(graph = JSONObject("""{"nodes":[{"params":{"overlay_path":"/local/2.mov"}}]}"""))
        val container = ProjectContainer("a", "Other workflow", listOf(item.id),
            JSONObject("""{"nodes":[{"params":{"files":["/local/3.mov","/local/3.mov"]}}]}"""))
        val settings = JSONObject().put("projectContainers", JSONArray().put(container.toJson()))
        assertEquals(files.map { it.path }.toSet(), projectReferencedPaths(listOf(item), settings))
        assertEquals(setOf(item.path), projectReferencedPaths(listOf(files.first()), JSONObject()))
    }

    @Test fun roundTripUsesOneBasedIndexesAndPreservesUnknownGraphFields() {
        val group = ProjectContainer("group", "片段", listOf("file2", "file1"),
            JSONObject("""{"custom":{"extension":123},"nodes":[],"connections":[],"logicBlocks":[]}"""))
        val value = group.toJson()
        val members = value.getJSONArray("items")
        assertEquals(1, members.getJSONObject(0).getInt("index"))
        // The persisted array order is not the UI order if an older implementation shuffled it.
        value.put("items", JSONArray().put(members.get(1)).put(members.get(0)))
        val settings = JSONObject().put("projectContainers", JSONArray().put(value))
        val restored = projectContainers(settings).single()
        assertEquals(group.id, restored.id)
        assertEquals(group.ids, restored.ids)
        assertEquals(123, restored.graph.getJSONObject("custom").getInt("extension"))
    }

    @Test fun cancelledOrFailedImportsDoNotCreateContainersOrRecreateRemovedTargets() {
        val current = listOf(ProjectContainer("target", "Existing", listOf("a")))
        assertEquals(current, projectImportGroups(current, null, "New", emptyList()))
        assertEquals(current, projectImportGroups(current, null, null, listOf("b")))
        assertEquals(null, projectImportGroups(current, "removed", null, listOf("b")))
        val created = requireNotNull(projectImportGroups(current, null, "New", listOf("b", "c")))
        assertEquals(listOf("Existing", "New"), created.map { it.name })
        assertEquals(listOf("b", "c"), created.last().ids)
    }

    @Test fun stagedAppendPreservesLiveOrderAndWorkflow() {
        val group = ProjectContainer("target", "Renamed", listOf("newer", "old"), JSONObject().put("rev", 2))
        val result = requireNotNull(projectImportGroups(listOf(group), "target", null, listOf("b", "a"))).single()
        assertEquals(listOf("newer", "old", "b", "a"), result.ids)
        assertEquals(2, result.graph.getInt("rev"))
        assertEquals("Renamed", result.name)
        assertEquals(listOf("newer", "old"), group.ids)
    }

    @Test fun separateJobsGetIndependentWorkflowSnapshotsAndSourceIndexes() {
        val workflow = JSONObject("""{"nodes":[{"type":"clip","params":{}}]}""")
        val group = ProjectContainer("group", "Group", files.map { it.id }, workflow)
        val jobs = projectContainerTasks(group, files)
        assertEquals(listOf(1, 2, 3), jobs.map { it.info.getInt("container_index") })
        assertEquals(5, jobs[1].info.getInt("duration"))
        jobs[0].graph.getJSONArray("nodes").getJSONObject(0).getJSONObject("params").put("start", 2)
        assertFalse(jobs[1].graph.toString().contains("start"))
        assertFalse(workflow.toString().contains("start"))
        assertFalse(files[0].info.has("container_index"))
        assertEquals(true, files[0].graph.getBoolean("original"))
    }

    @Test fun concatenateAndImageSequenceInjectOrderedPathsOnce() {
        for (type in listOf("concatMedia", "imageToVideo")) {
            val params = JSONObject().put("order_mode", "manual").put("manual_order", "3, 1, 3")
            val node = JSONObject().put("type", type).put("params", params)
            val graph = JSONObject().put("nodes", JSONArray().put(node))
            val group = ProjectContainer("group", "Group", files.map { it.id }, graph)
            val job = projectContainerTasks(group, files).single()
            assertEquals(files[2].id, job.id)
            val ordered = job.graph.getJSONArray("nodes").getJSONObject(0).getJSONObject("params").getJSONArray("files")
            assertEquals(listOf("/local/3.mov", "/local/1.mov", "/local/3.mov"), List(ordered.length()) { ordered.getString(it) })
            assertFalse(params.has("files"))
            params.put("manual_order", "1,4")
            assertThrows(IllegalArgumentException::class.java) { projectContainerTasks(group, files) }
        }
    }
}
