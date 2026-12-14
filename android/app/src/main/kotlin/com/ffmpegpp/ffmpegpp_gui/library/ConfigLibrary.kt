package com.ffmpegpp.ffmpegpp_gui

import android.net.Uri
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.io.File

class ConfigLibrary(val app: MobileApp) {
    private val files = PresetFiles(app.context.filesDir)
    private val writes = Mutex()
    internal var snapshot by mutableStateOf(PresetSnapshot())
        private set
    internal var loading by mutableStateOf(true)
        private set
    internal var quickTab by mutableStateOf(false)
    internal var quickEdit: QuickEdit? by mutableStateOf(null)
    internal var search by mutableStateOf("")
    internal var error: String? by mutableStateOf(null)
    internal val transfer = PresetTransfer(app)

    private var original: LibraryPreset? = null
    private var templateChanged = false
    private var pendingSave: Job? = null
    private val templateWrites = Mutex()
    var editingTemplate: MediaItem? by mutableStateOf(null)
        private set

    init {
        reload()
        // A hardware shortcut or share intent can also leave an editor without a Back event.
        app.scope.launch {
            snapshotFlow { app.route }.collect { route ->
                if (route != "editor" && editingTemplate != null) finishTemplate(false)
                if (route != "quick") quickEdit = null
            }
        }
    }

    internal fun reload() {
        app.runJob {
            writes.withLock {
                loading = true
                try { snapshot = withContext(Dispatchers.IO) { files.load() } }
                finally { loading = false }
            }
        }
    }

    internal fun suggestName(raw: String, except: LibraryPreset? = null): String =
        uniquePresetName(raw.trim().ifBlank { app.t("新配置", "New configuration") },
            snapshot.entries.filterNot { it === except }.map { it.name })

    // Update Compose only after persistence succeeds. Stale dialog instances cannot replace newer edits.
    internal suspend fun store(entry: LibraryPreset, previous: LibraryPreset? = null): LibraryPreset = writes.withLock {
        if (previous != null) check(previous in snapshot.entries) { app.t("配置已更改，请重新打开", "Configuration changed. Reopen it.") }
        val name = if (previous?.name == entry.name) entry.name else suggestName(entry.name, previous)
        val saved = withContext(Dispatchers.IO) {
            val next = entry.changed(name)
            files.commit(previous, next)
            next
        }
        snapshot = snapshot.copy(entries = listOf(saved) + snapshot.entries.filterNot { it === previous })
        saved
    }

    internal suspend fun delete(entry: LibraryPreset) = writes.withLock {
        check(entry in snapshot.entries) { app.t("该配置已更改", "The preset has changed") }
        withContext(Dispatchers.IO) { files.commit(entry, null) }
        snapshot = snapshot.copy(entries = snapshot.entries - entry)
    }

    fun save(name: String, graph: JSONObject, kind: String) {
        app.runJob {
            require(!graph.isReadOnlyPreset()) { app.t("只读扩展不可重新保存", "Cannot resave read-only extensions") }
            val saved = store(LibraryPreset.fromGraph(name, graph, kind))
            quickTab = false
            app.toast(app.t("已保存到配置库：", "Saved to library: ") + saved.name)
        }
    }

    fun importConfig(uri: Uri) {
        app.go("library")
        transfer.enqueue(uri)
    }

    internal fun pipeline() = QuickPipeline(nodeCatalog() + app.plugins.nodes())

    internal fun openTemplate(entry: LibraryPreset) {
        if (editingTemplate != null || !entry.editable || entry.quick) return
        original = entry
        templateChanged = false
        editingTemplate = MediaItem("config_" + entry.id, "", entry.name, entry.kind.ifBlank { "video" }, graph = entry.graph.presetCopy())
        app.go("editor")
    }

    fun updateTemplate(graph: JSONObject) {
        val item = editingTemplate ?: return
        editingTemplate = item.copy(graph = graph.presetCopy())
        templateChanged = true
        pendingSave?.cancel()
        pendingSave = app.runJob {
            delay(400)
            // Once the disk operation starts it must publish its revision even across rapid edits.
            pendingSave = null
            templateWrites.withLock { flushTemplate() }
        }
    }

    private suspend fun flushTemplate() {
        val base = original ?: return
        val item = editingTemplate ?: return
        if (!templateChanged) return
        original = store(base.changed(newGraph = item.graph), base)
        templateChanged = editingTemplate !== item
    }

    fun closeTemplate() = finishTemplate(true)

    private fun finishTemplate(navigate: Boolean) {
        val session = editingTemplate?.id ?: return
        pendingSave?.cancel()
        app.runJob {
            templateWrites.withLock {
                if (editingTemplate?.id != session) return@withLock
                try {
                    while (templateChanged) flushTemplate()
                } catch (e: Exception) {
                    if (e is CancellationException) throw e
                    // Never trap the user in the editor on a write conflict. Keep their work for recovery.
                    val draft = requireNotNull(editingTemplate)
                    recovery = requireNotNull(original).changed(asCopy = true, newGraph = draft.graph)
                    error = e.message
                }
                editingTemplate = null
                original = null
                if (navigate && app.route == "editor") app.back()
            }
        }
    }

    internal var recovery by mutableStateOf<LibraryPreset?>(null)
}

/** Serialize multi-share URI imports so every file receives its own preview/confirmation. */
internal class PresetTransfer(private val app: MobileApp) {
    private val codec = PresetExchange(app.context.cacheDir, nodeCatalog().mapTo(hashSetOf()) { it.type }) { action, params ->
        app.backend.request(action, params)
    }
    private val queue = ArrayDeque<Uri>()
    private var source: File? = null
    var busy by mutableStateOf(false)
        private set
    var importing: PresetImport? by mutableStateOf(null)
        private set
    var message by mutableStateOf<String?>(null)
    var picking = false
    var export: File? by mutableStateOf(null)
        private set
    var suggestedName by mutableStateOf("")
        private set
    private var exportNotes = emptyList<String>()
    private var forced = false

    fun enqueue(uri: Uri) {
        queue.addLast(uri)
        advance()
    }

    private fun advance() {
        if (busy || importing != null || source != null || export != null || queue.isEmpty()) return
        val uri = queue.removeFirst()
        process {
            val file = app.importFile(uri, "preset_imports")
            source = file
            require(file.extension.lowercase() in setOf("json", "fppx", "fppx2", "fppx3")) {
                app.t("请选择 FPPX 或 JSON 配置文件", "Choose a FPPX or JSON configuration")
            }
            decode(file, "")
        }
    }

    private fun process(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        message = null
        app.runJob {
            try { action() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { message = e.message ?: e.javaClass.simpleName }
            finally { busy = false }
        }
    }

    private suspend fun decode(file: File, password: String) {
        val result = withContext(Dispatchers.IO) { codec.decode(file, file.name, password, forced) }
        importing = result
        if (result is PresetImport.Preview) clearSource()
        if (result == PresetImport.Password && password.isNotEmpty()) {
            message = app.t("口令错误或文件已损坏", "Wrong password or damaged file")
        }
    }

    fun retry(password: String = "", force: Boolean = false) {
        val file = source ?: return
        forced = forced || force
        process { decode(file, password) }
    }

    private fun clearSource() {
        source?.let { app.scope.launch(Dispatchers.IO) { it.delete() } }
        source = null
    }

    fun dismiss() {
        if (busy) return
        clearSource()
        forced = false
        importing = null
        message = null
        advance()
    }

    fun prepareExport(entry: LibraryPreset, format: PresetFormat, password: String, algorithm: Int,
                      finished: (Boolean) -> Unit) {
        if (busy || export != null) return
        val pipeline = app.library.pipeline()
        process {
            var temp: File? = null
            try {
                val ext = if (format == PresetFormat.JSON) ".json" else ".fppx"
                val file = withContext(Dispatchers.IO) {
                    val graph = if (entry.quick && format != PresetFormat.JSON) pipeline.graph(entry) else null
                    val file = File.createTempFile("preset-out-", ext, app.context.cacheDir)
                    temp = file
                    val notes = codec.encode(file, entry, format, password, algorithm, graph)
                    check(file.length() > 0) { app.t("导出文件为空", "Empty export file") }
                    file to notes
                }
                exportNotes = file.second
                suggestedName = safeFileName(entry.name + ext)
                export = file.first
            } finally {
                if (export == null) temp?.let { app.scope.launch(Dispatchers.IO) { it.delete() } }
                finished(export != null)
            }
        }
    }

    fun finishExport(uri: Uri?) {
        val file = export ?: return
        export = null
        picking = false
        app.runJob {
            try {
                if (uri != null) {
                    app.exportFile(file, uri)
                    app.toast((listOf(app.t("配置已导出", "Configuration exported")) + exportNotes).joinToString("\n"))
                }
            } finally {
                withContext(Dispatchers.IO) { file.delete() }
                advance()
            }
        }
    }
}
