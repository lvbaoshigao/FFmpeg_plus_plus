package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.compose.runtime.*
import androidx.core.content.FileProvider
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.conflate
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.LocalDate
import java.util.Locale

class MobileApplication : Application() {
    lateinit var app: MobileApp
        private set

    override fun onCreate() {
        super.onCreate()
        val defaultHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                File(filesDir, "last_crash.txt").writeText(
                    "FFmpeg++ " + BuildConfig.VERSION_NAME + " · " + LocalDate.now() + "\n" +
                        error.stackTraceToString().take(256 * 1024)
                )
            } finally { defaultHandler?.uncaughtException(thread, error) }
        }
        HyperOsIsland.ensureChannels(this)
        app = MobileApp(this)
    }
}

internal fun JSONObject.withChanges(changes: Map<String, Any>): JSONObject {
    val next = JSONObject()
    for (key in keys()) next.put(key, get(key))
    for ((key, value) in changes) next.put(key, value)
    return next
}

internal val mainPages = listOf("project", "queue", "library", "settings", "plugins")

class MobileApp internal constructor(val context: Context, loadBackend: () -> Transport = { NativeTransport }) {
    internal val pageShortcuts = MutableSharedFlow<ShortcutSpec>(extraBufferCapacity = 4)
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val disk = Dispatchers.IO.limitedParallelism(1)
    private val preferences = DocumentStore(File(context.filesDir, "mobile_settings.json"), 8 shl 20)
    private val project = DocumentStore(File(context.filesDir, "mobile_project.json"), 32 shl 20)
    var settings by mutableStateOf(JSONObject())
        private set
    val zh: Boolean get() = when (settings.optString("language", "zh")) {
        "system", "auto" -> Locale.getDefault().language == "zh"
        "zh", "zh_CN", "zh-CN" -> true
        else -> settings.optString("language").startsWith("plugin:") && plugins.fallbackLanguage == "zh"
    }
    fun t(zh: String, en: String): String {
        val fallback = if (this.zh) zh else en
        if (!settings.optString("language").startsWith("plugin:")) return fallback
        return languageKeys[zh]?.let { plugins.text(it, fallback) } ?: fallback
    }
    internal var checkedUpdates = false
    var loaded by mutableStateOf(false)
        private set
    var route by mutableStateOf("project")
        private set
    var lastNavigationWasBack by mutableStateOf(false)
        private set
    private val backStack = ArrayDeque<String>()
    // Both the media list and the containers stored in settings may reference local copies.
    internal var projectReferencesReadable = false
        private set
    val media = mutableStateListOf<MediaItem>()
    val selected = mutableStateListOf<String>()
    var activeId by mutableStateOf("")
    var projectOverride by mutableStateOf<MediaItem?>(null)
    val active get() = projectOverride?.takeIf { it.id == activeId } ?: media.firstOrNull { it.id == activeId }
    val logs = mutableStateListOf<AppLog>()
    private val logWrites = Channel<Pair<File, String>>(128)
    val backend = NativeBackend(scope, File(context.applicationInfo.nativeLibraryDir), context.cacheDir,
        emit = { log(it, "error", "backend") }, load = loadBackend)
    internal val mcp by lazy { McpService(this) }
    val plugins by lazy { PluginStore(this) }
    val library by lazy { ConfigLibrary(this) }
    val queue by lazy { TaskQueue(this) }

    init {
        scope.launch(disk) {
            for ((file, line) in logWrites) {
                try {
                    if (line.isEmpty()) file.delete()
                    else {
                        file.parentFile?.mkdirs()
                        if (file.length() > 10 * 1024 * 1024) file.writeText(line) else file.appendText(line)
                    }
                } catch (e: Exception) { android.util.Log.w("FFmpeg++", "Log write failed", e) }
            }
        }
        scope.launch {
            val legacy = File(context.filesDir, "ffmpegpp_gui/settings.json")
            val (savedSettings, files) = withContext(disk) {
                val prefs = runCatching {
                    preferences.load { JSONObject(it).normalizeAppearance() } ?: if (legacy.isFile && legacy.length() <= 4 shl 20)
                        importPreferences(JSONObject(legacy.readText())) else JSONObject()
                }.onFailure { log(it.message.orEmpty(), "error", "settings") }.getOrNull()
                val items = runCatching {
                    project.load { text -> restoredProject(JSONArray(text)) }.orEmpty()
                }.onFailure { log(it.message.orEmpty(), "error", "project") }.getOrNull()
                prefs to items
            }
            projectReferencesReadable = files != null && savedSettings != null
            val config = savedSettings ?: JSONObject()
            val encodeSettings = prepareSettingsEncoder(config, projectReadable = files != null)
            settings = config
            backend.trace = { action, millis, pending ->
                if (settings.optBoolean("veryVerboseLogs")) {
                    log("$action · $millis ms · $pending pending", "debug", "backend")
                }
            }
            if (files != null) {
                media.addAll(files)
                activeId = files.firstOrNull()?.id.orEmpty()
            } else {
                toast(t("项目记录读取失败，已保留原文件。本次项目更改无法保存。",
                    "Could not load project. The original file was preserved. Changes will not be saved."))
            }
            val crashTime = File(context.filesDir, "last_crash.txt").lastModified()
            if (crashTime > settings.optLong("lastCrashShown")) {
                put("lastCrashShown", crashTime)
                go("crash")
            }
            loaded = true
            if (settings.optBoolean("mcpEnabled")) mcp.restart()
            if (!settings.optBoolean("noPreload")) {
                library
                if (settings.optBoolean("pluginsEnabled")) plugins
            }
            if (savedSettings != null) {
                persist(preferences, { settings }, encodeSettings)
            } else {
                toast(t("设置读取失败，已保留原文件。本次设置更改无法保存。",
                    "Could not load settings. The original file was preserved. Changes will not be saved."))
            }
            if (files != null) {
                persist(project, { media.toList() }) { items -> JSONArray(items.map { it.toJson() }).toString() }
            }
            runJob {
                val data = backend.request("check_env").optJSONObject("data")
                log(data?.optString("ffmpeg_version")?.ifBlank { null } ?: "FFmpeg++", source = "backend")
            }
        }
    }

    // Only the most recent full snapshot is needed. Finish each atomic write before
    // consuming the next, including while a slider generates changes rapidly.
    private fun <T> persist(store: DocumentStore, read: () -> T, encode: (T) -> String) {
        scope.launch {
            snapshotFlow(read).conflate().collect { snapshot ->
                try { withContext(disk) { store.write(encode(snapshot)) } }
                catch (e: Exception) { log(e.message.orEmpty(), "error", "storage") }
            }
        }
    }

    fun put(key: String, value: Any) = putSettings(mapOf(key to value))

    // Publish a complete preset in one snapshot. Observers must not see half-applied themes.
    internal fun putSettings(changes: Map<String, Any>) {
        if (changes.isEmpty()) return
        settings = settings.withChanges(changes)
        if (changes["pluginsEnabled"] == false && route in listOf("plugins", "market")) go("settings")
    }

    fun go(page: String) {
        if (page == route) return
        lastNavigationWasBack = false
        if (page in mainPages) {
            backStack.clear()
            projectOverride = null
        } else backStack.addLast(route)
        route = page
        if (settings.optBoolean("debugMode")) log(page, "debug", "navigation")
    }

    fun back() {
        lastNavigationWasBack = true
        route = backStack.removeLastOrNull() ?: "project"
        if (route in mainPages) projectOverride = null
    }

    fun applyGraph(graph: JSONObject, ids: List<String> = listOf(activeId)) {
        if (projectOverride?.id == activeId && ids == listOf(activeId) && updateContainerGraph(this, graph)) return
        val targets = ids.toSet()
        media.indices.forEach { i ->
            val item = media[i]
            if (item.id in targets) media[i] = item.copy(graph = graph.copyJson())
        }
    }

    private fun logFile(): File {
        val folder = settings.optString("logSavePath").takeIf { it.startsWith('/') }
            ?.let { File(it) } ?: File(context.filesDir, "logs")
        return File(folder, "ffmpegpp_" + LocalDate.now() + ".log")
    }

    fun log(message: String, level: String = "info", source: String = "app") {
        if (level == "debug" && !settings.optBoolean("debugMode") && !settings.optBoolean("veryVerboseLogs")) return
        val entry = AppLog(System.currentTimeMillis(), message.take(8192), level, source)
        scope.launch {
            if (logs.size >= 2000) logs.removeRange(0, 100)
            logs.add(entry)
            if (settings.optBoolean("saveLogs") && level != "progress") {
                logWrites.trySend(logFile() to "${entry.time} [$level][$source] ${entry.message}\n")
            }
        }
    }

    fun clearLogs() {
        logs.clear()
        val file = logFile()
        scope.launch { logWrites.send(file to "") }
    }

    fun toast(message: String) {
        scope.launch { Toast.makeText(context, message.take(300), Toast.LENGTH_LONG).show() }
    }

    fun runJob(block: suspend () -> Unit): Job = scope.launch {
        try { block() }
        catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            val message = e.message ?: e.javaClass.simpleName
            log(message, "error")
            toast(message)
        }
    }

    suspend fun importFile(uri: Uri, folder: String = "imports", displayName: String? = null): File = withContext(Dispatchers.IO) {
        require(uri.scheme == "content") { t("请选择文档", "Select a document") }
        val root = context.filesDir.canonicalFile
        val directory = File(root, folder).canonicalFile
        require(directory.path.startsWith(root.path + File.separator))
        directory.mkdirs()
        val resolver = context.contentResolver
        val safeName = safeFileName(displayName ?: resolver.importDisplayName(uri))
        var dest = File(directory, safeName)
        while (!dest.createNewFile()) dest = File(directory, uid().take(8) + "_" + safeName)
        try {
            checkNotNull(resolver.openInputStream(uri)).use { input ->
                dest.outputStream().buffered().use { out ->
                    val buffer = ByteArray(128 * 1024)
                    while (true) {
                        ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        out.write(buffer, 0, count)
                    }
                }
            }
            dest
        } catch (e: Throwable) {
            dest.delete()
            throw e
        }
    }

    suspend fun exportFile(file: File, uri: Uri) = withContext(Dispatchers.IO) {
        checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { out ->
            file.inputStream().use { it.copyTo(out, 128 * 1024) }
        }
        Unit
    }

    fun open(file: File) = launchFile(file, false)
    fun share(file: File) = launchFile(file, true)
    private fun launchFile(file: File, share: Boolean) {
        runJob {
            require(file.isFile) { t("文件不存在", "File not found") }
            val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
                ?: "application/octet-stream"
            val intent = if (share) Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
                else Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            context.startActivity((if (share) Intent.createChooser(intent, null) else intent)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    fun openUrl(url: String) {
        runJob {
            val uri = Uri.parse(url)
            require(uri.scheme in setOf("http", "https", "mailto"))
            context.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}
