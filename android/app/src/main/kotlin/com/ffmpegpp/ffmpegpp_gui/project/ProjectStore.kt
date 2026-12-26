package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject

private const val CONTAINERS = "projectContainers"

/** Detach saved containers before publishing settings when their media cannot be loaded.
 * The session can still edit temporary containers and save unrelated preferences. */
internal fun prepareSettingsEncoder(loaded: JSONObject, projectReadable: Boolean): (JSONObject) -> String {
    if (projectReadable) return { it.toString() }
    val original = loaded.remove(CONTAINERS)
    return { current ->
        JSONObject().apply {
            for (key in current.keys()) if (key != CONTAINERS) put(key, current.get(key))
            // Preserve unknown fields, explicit JSON null and the absence of this key.
            if (original != null) put(CONTAINERS, original)
        }.toString()
    }
}

// Media IDs also key selections and container references. Reject partial snapshots
// so DocumentStore keeps the last file intact if an entry cannot be represented.
internal fun restoredProject(data: JSONArray): List<MediaItem> {
    val seen = hashSetOf<String>()
    return List(data.length()) { index ->
        val row = requireNotNull(data.optJSONObject(index)) { "Invalid project item at $index" }
        val id = row.opt("id") as? String
        require(!id.isNullOrBlank() && seen.add(id)) { "Invalid or duplicate project ID at $index" }
        MediaItem.fromJson(row)
    }
}

internal data class ProjectContainer(
    val id: String,
    val name: String,
    val ids: List<String> = emptyList(),
    val graph: JSONObject = JSONObject()
) {
    fun toJson() = JSONObject().put("id", id).put("name", name).put("pipelineGraph", graph)
        .put("items", JSONArray().apply {
            ids.forEachIndexed { i, id -> put(JSONObject().put("fileId", id).put("index", i + 1)) }
        })
}

internal fun projectContainers(settings: JSONObject): List<ProjectContainer> =
    settings.optJSONArray(CONTAINERS)?.objects().orEmpty().mapNotNull { record ->
        val id = record.optString("id")
        if (id.isBlank()) return@mapNotNull null
        val ids = record.optJSONArray("items")?.objects().orEmpty()
            .sortedBy { it.optInt("index") }
            .map { it.optString("fileId") }.filter(String::isNotBlank).distinct()
        ProjectContainer(id, record.optString("name"), ids, record.optJSONObject("pipelineGraph") ?: JSONObject())
    }.distinctBy { it.id }

/** Other media and container workflows can still use a removed file as a secondary input. */
internal fun projectReferencedPaths(media: List<MediaItem>, settings: JSONObject): Set<String> = buildSet {
    fun collect(value: Any?) {
        when (value) {
            is String -> if (value.startsWith('/')) add(value)
            is JSONObject -> value.keys().forEach { collect(value.opt(it)) }
            is JSONArray -> for (index in 0 until value.length()) collect(value.opt(index))
        }
    }
    for (item in media) {
        add(item.path)
        collect(item.graph)
    }
    projectContainers(settings).forEach { collect(it.graph) }
}

/** Resolve against the current snapshot after the copies finish. Null means the target was removed. */
internal fun projectImportGroups(
    groups: List<ProjectContainer>, target: String?, newName: String?, ids: List<String>
): List<ProjectContainer>? {
    if (ids.isEmpty()) return groups
    if (target == null) return if (newName == null) groups else groups + ProjectContainer(uid(), newName, ids)
    val index = groups.indexOfFirst { it.id == target }
    if (index < 0) return null
    val group = groups[index]
    return groups.toMutableList().apply { this[index] = group.copy(ids = group.ids + ids) }
}

internal fun MobileApp.saveProjectContainers(containers: List<ProjectContainer>) {
    put(CONTAINERS, JSONArray().apply { containers.forEach { put(it.toJson()) } })
}

internal fun MobileApp.updateProjectContainer(id: String, change: (ProjectContainer) -> ProjectContainer): Boolean {
    val groups = projectContainers(settings).toMutableList()
    val index = groups.indexOfFirst { it.id == id }
    if (index < 0) return false
    groups[index] = change(groups[index])
    saveProjectContainers(groups)
    return true
}

internal fun MobileApp.newProjectContainer(name: String, ids: List<String> = emptyList()): ProjectContainer {
    val container = ProjectContainer(uid(), name.trim(), ids)
    val moved = ids.toSet()
    val rest = projectContainers(settings).map { it.copy(ids = it.ids - moved) }
    saveProjectContainers(rest + container)
    return container
}

/** Editor target is transient. Its id belongs to the container, never to a member file. */
fun updateContainerGraph(app: MobileApp, graph: JSONObject): Boolean {
    val current = app.projectOverride ?: return false
    if (current.id != app.activeId) return false
    val snapshot = graph.copyJson()
    if (!app.updateProjectContainer(current.id) { it.copy(graph = snapshot) }) return false
    app.projectOverride = current.copy(graph = snapshot)
    return true
}

internal fun MobileApp.projectTarget(items: List<MediaItem>, route: String? = null) {
    projectOverride = null
    activeId = items.firstOrNull()?.id.orEmpty()
    selected.clear()
    if (items.size > 1) selected.addAll(items.map { it.id })
    if (route != null) go(route)
}

internal fun MobileApp.editProjectContainer(container: ProjectContainer, first: MediaItem) {
    selected.clear()
    activeId = container.id
    projectOverride = first.copy(id = container.id, name = container.name, graph = container.graph.copyJson())
    go("editor")
}

/** Queue records use a snapshot. File-specific graphs and the container graph remain independent. */
internal fun projectContainerTasks(container: ProjectContainer, members: List<MediaItem>): List<MediaItem> {
    if (members.isEmpty()) return emptyList()
    val graph = container.graph.copyJson()
    val mergeNodes = graph.optJSONArray("nodes")?.objects().orEmpty()
        .filter { it.optString("type") in setOf("concatMedia", "imageToVideo") }
    if (mergeNodes.isEmpty()) {
        return members.mapIndexed { index, item ->
            item.copy(info = item.info.copyJson().put("container_index", index + 1), graph = graph.copyJson())
        }
    }
    var primary = members.first()
    for ((index, node) in mergeNodes.withIndex()) {
        val params = node.optJSONObject("params") ?: JSONObject().also { node.put("params", it) }
        val files = if (params.optString("order_mode") == "manual") {
            projectManualOrder(members, params.optString("manual_order"))
        } else members
        if (index == 0) primary = files.first()
        params.put("files", JSONArray(files.map { it.path }))
    }
    return listOf(primary.copy(graph = graph))
}

internal val MediaItem.projectBytes: Long get() = info.optLong("size", (info.optDouble("size_mb", 0.0) * 1048576).toLong())
internal val MediaItem.projectSeconds: Double get() = info.optDouble("duration", 0.0)
internal val MediaItem.projectNodeCount: Int get() = graph.optJSONArray("nodes")?.length() ?: 0

internal fun JSONObject.projectValue(key: String): String? = optString(key).trim()
    .takeUnless { it.isEmpty() || it.equals("N/A", true) || it.equals("null", true) }

internal fun MobileApp.projectKind(kind: String) = when (kind) {
    "image" -> t("图片", "Image")
    "audio" -> t("音频", "Audio")
    else -> t("视频", "Video")
}

internal fun MobileApp.projectSummary(item: MediaItem) = listOfNotNull(
    projectKind(item.kind),
    item.info.projectValue(if (item.kind == "audio") "audio_codec" else "resolution"),
    item.projectSeconds.takeIf { it > 0 && item.kind != "image" }?.let(::projectTime),
    item.projectBytes.takeIf { it > 0 }?.let(::projectSize)
).joinToString("  ·  ")
