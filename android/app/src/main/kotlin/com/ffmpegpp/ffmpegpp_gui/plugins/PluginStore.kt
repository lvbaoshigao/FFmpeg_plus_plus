package com.ffmpegpp.ffmpegpp_gui

import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import java.io.File
import java.util.Locale
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

class PluginStore(val app: MobileApp) {
    private val schemas by lazy { PluginSchemas { path ->
        app.context.assets.open("plugin_sdk/$path").bufferedReader().use { it.readText() }
    } }
    private val disk by lazy { PluginDisk(app.context.filesDir, schemas, ::checkPluginImage) }
    private val runtime by lazy { PluginRuntime(app.backend, disk) }
    internal val market by lazy { PluginMarket(File(app.context.cacheDir, "plugin-market"), schemas) { message, level -> app.log(message, level, "plugins") } }
    internal val vault by lazy { MarketVault(app.context) }
    private val lock = Mutex()
    @Volatile private var generation = 0L
    private var records by mutableStateOf<Map<String, InstalledPlugin>>(emptyMap())
    internal val installed get() = records.values.toList()
    internal var loading by mutableStateOf(true)
        private set
    internal var errorMessage by mutableStateOf<String?>(null)
        private set
    internal var runtimeReady by mutableStateOf(false)
        private set
    internal val feature get() = app.settings.optBoolean("pluginsEnabled")
    private val active get() = if (feature) records.values.filter { it.enabled && it.verified } else emptyList()
    private val languages by androidx.compose.runtime.derivedStateOf {
        pluginLanguages(active.associate { it.id to it.manifest.json.pluginItems("language_packs") }, app.settings.optString("language"))
    }
    private val language get() = languages.primary
    val fallbackLanguage: String get() = language?.optString("fallback", "en") ?: "en"
    val rtl: Boolean get() {
        val pack = language ?: return false
        if (pack.has("direction")) return pack.getString("direction") == "rtl"
        return pack.getString("locale").replace('_', '-').substringBefore('-').lowercase() in setOf("ar", "fa", "he", "ur", "ps", "dv", "yi")
    }
    fun text(key: String, fallback: String): String = languages.translation(key, fallback)
    fun text(key: String, fallback: String, arguments: Map<String, Any>): String = languages.translation(key, fallback, arguments)
    internal val locale: String get() {
        val value = app.settings.optString("pluginLanguage").ifBlank { app.settings.optString("language", "zh") }
        return pluginLocale(when {
            value.startsWith("plugin:") -> language?.getString("locale") ?: "en"
            value == "system" || value == "auto" -> Locale.getDefault().toLanguageTag()
            else -> value
        })
    }
    internal fun icon(key: String): Pair<PluginBuild, String>? {
        val selected = app.settings.optString("pluginIconPack")
        if (selected.isEmpty()) return null
        val p = active.firstOrNull { it.id == selected.substringBefore('/') } ?: return null
        val pack = p.manifest.json.pluginItems("icon_packs").firstOrNull { it.getString("id") == selected.substringAfter('/') } ?: return null
        val path = pack.getJSONObject("icons").optString(key).ifEmpty { return null }
        return p.build to path
    }
    init {
        app.scope.launch {
            snapshotFlow { app.loaded && feature }.collectLatest { enabled ->
                generation++
                if (enabled) refresh() else {
                    records = records.mapValues { it.value.copy(verified = false) }
                    loading = false
                }
            }
        }
    }
    internal suspend fun refresh() = lock.withLock {
        loading = true
        errorMessage = null
        try {
            if (!app.settings.has("pluginMarketSources")) importMarketPreferences()
            val all = withContext(Dispatchers.IO) { disk.load() }.toMutableMap()
            records = all.toMap()
            if (!feature) return@withLock
            runtimeReady = try { withContext(Dispatchers.IO) { runtime.register() } }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { app.log(e.message.orEmpty(), "warning", "plugins"); false }
            val pending = all.values.filter { it.enabled }.map { it.id }.toMutableSet()
            while (pending.isNotEmpty()) {
                val id = pending.firstOrNull { key -> all.getValue(key).manifest.dependencies.keys.none { it in pending } } ?: pending.first()
                pending.remove(id)
                val plugin = all.getValue(id)
                all[id] = try {
                    all.checkDependencies(plugin)
                    verify(plugin)
                    plugin.copy(verified = true, issue = null)
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) {
                    app.log("$id · " + e.message, "error", "plugins")
                    plugin.copy(issue = e.message ?: "Verification failed")
                }
            }
            records = all.toMap()
            if (!app.settings.optString("language").startsWith("plugin:")) {
                languages.key?.let { app.put("language", it) }
            }
            if (!app.settings.has("pluginIconPack") && app.settings.has("iconPackId")) {
                app.put("pluginIconPack", app.settings.optString("iconPackId"))
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            records = emptyMap()
            errorMessage = e.message ?: "Plugin registry unavailable"
            app.log(errorMessage.orEmpty(), "error", "plugins")
        } finally { loading = false }
    }
    private suspend fun importMarketPreferences() {
        val legacy = withContext(Dispatchers.IO) {
            val file = File(app.context.filesDir, "plugin_marketplace.json")
            if (!file.isFile) return@withContext null
            runCatching {
                val old = pluginJson(file.inputStream().use { it.pluginBytes(128 * 1024) }) as JSONObject
                require(old.get("version") == 1 && old.getJSONArray("sources").length() <= 32)
                val sources = old.pluginItems("sources").map { PluginSource(it.getString("location"), it.optString("ref", "main")) }
                JSONArray(sources.distinctBy { it.key }.filterNot { it.builtin }.take(31).map { it.json() }) to old.optBoolean("hide_source_warning")
            }.onFailure { app.log("Invalid legacy plugin market settings", "warning", "plugins") }.getOrNull()
        } ?: return
        if (!app.settings.has("pluginMarketSources")) {
            app.put("pluginMarketSources", legacy.first)
            app.put("pluginHideSourceWarning", legacy.second)
        }
    }
    private suspend fun verify(plugin: InstalledPlugin) {
        val language = locale
        withContext(Dispatchers.IO) { runtime.verify(plugin, language, BuildConfig.VERSION_NAME) }
    }
    // Never log the content URI, private paths, credentials or raw network exceptions.
    internal fun installLog(message: String, level: String = "info") = app.log(message, level, "plugin-install")
    private suspend fun <T> installStep(stage: String, block: suspend () -> T): T {
        installLog(stage)
        try { return block() }
        catch (e: CancellationException) { installLog(app.t("操作已取消", "Cancelled")); throw e }
        catch (e: Exception) {
            val field = e.message?.substringAfter("Invalid field: ", "")?.takeIf { it.matches(Regex("manifest[.A-Za-z0-9_\\[\\]]{1,180}")) }
            installLog(app.t("失败", "Failed") + " · $stage · " + e.javaClass.simpleName + (field?.let { " · $it" } ?: ""), "error")
            throw e
        }
    }
    internal suspend fun inspect(uri: Uri): PluginPackage = installStep(app.t("读取本地安装包", "Reading local package")) {
        withContext(Dispatchers.IO) {
            require(uri.scheme == "content")
            val bytes = requireNotNull(app.context.contentResolver.openInputStream(uri)).use { it.pluginBytes(pluginPackageLimit) }
            disk.inspect(bytes, text = app::t) { installLog(it) }
        }
    }
    internal suspend fun download(source: PluginSource, module: MarketModule, progress: (Int, Int) -> Unit) =
        installStep(app.t("市场下载", "Market download") + " · " + module.id) {
            withContext(Dispatchers.IO) {
                check(feature && module.compatible(BuildConfig.VERSION_NAME))
                val bytes = market.download(module, vault.read(source), progress)
                installLog(app.t("下载完成，核对包标识和版本", "Downloaded, verifying identity and version"))
                disk.inspect(bytes, module, app::t) { installLog(it) }
            }
        }
    private suspend fun commit(id: String, replacement: InstalledPlugin?, invalidate: Boolean = false) {
        val next = records.changePlugin(id, replacement, invalidate)
        // Once the atomic write starts, retain ownership through publication even if the screen closes.
        withContext(NonCancellable) {
            withContext(Dispatchers.IO) { disk.commit(next) }
            records = next
        }
        app.log("$id · " + (replacement?.manifest?.version ?: "removed"), source = "plugins")
    }
    private fun requireReady() {
        check(feature && !loading && errorMessage == null) { "插件功能不可用 / Plugins unavailable" }
    }
    private fun checkCurrent(p: InstalledPlugin) {
        requireReady()
        check(records[p.id] === p) { "插件已更改，请重试 / Plugin changed. Try again." }
    }
    internal suspend fun install(pkg: PluginPackage, forcePlatform: Boolean = false) =
        installStep(app.t("安装", "Install") + " · "+pkg.manifest.id+" @ "+pkg.manifest.version) { lock.withLock {
        requireReady()
        val manifest = pkg.manifest
        manifest.checkInstall(BuildConfig.VERSION_NAME, forcePlatform)
        if (!manifest.supported) installLog(app.t("强行安装，当前系统禁止启用", "Forced installation, activation blocked"), "warning")
        val old = records[manifest.id]
        installLog("SHA-256 · "+pkg.digest)
        installLog(if (old == null) app.t("新安装", "New installation") else app.t("升级", "Upgrade") + " · "+old.manifest.version+" → "+manifest.version)
        require(old == null || old.manifest.semVer < manifest.semVer) { "只能更新至更高版本 / A newer version is required" }
        require(old != null || records.size < 256)
        val settings = manifest.preferences(old?.settings ?: JSONObject(), true)
        withContext(NonCancellable) {
            installLog(app.t("写入暂存目录", "Staging files") + " · "+pkg.files.size)
            val build = withContext(Dispatchers.IO) { disk.stage(pkg) }
            installLog(app.t("保存插件注册表和设置", "Committing registry and settings"))
            try { commit(manifest.id, InstalledPlugin(build, old?.build, settings = settings), true) }
            catch (e: Exception) { withContext(Dispatchers.IO) { disk.remove(build) }; throw e }
            old?.previous?.let { withContext(Dispatchers.IO) { disk.remove(it) } }
            installLog(app.t("安装完成 · 默认停用，未授予权限", "Installed disabled, no grants") + " · "+manifest.id)
        }
    } }
    internal suspend fun enable(p: InstalledPlugin, grants: Set<String>, previewAccepted: Boolean) = lock.withLock {
        checkCurrent(p)
        p.manifest.checkInstall(BuildConfig.VERSION_NAME, false)
        require(!p.manifest.info.getBoolean("IsPreview") || previewAccepted)
        require(p.manifest.grants.containsAll(grants))
        records.checkDependencies(p)
        verify(p)
        checkCurrent(p)
        commit(p.id, p.copy(enabled = true, grants = grants.toSet(), verified = true, issue = null))
    }
    internal suspend fun disable(p: InstalledPlugin) = lock.withLock { checkCurrent(p); commit(p.id, p.disabled(), true) }
    internal suspend fun setNode(p: InstalledPlugin, id: String, enabled: Boolean) = lock.withLock {
        checkCurrent(p)
        require(p.manifest.nodes.any { it.getString("id") == id })
        commit(p.id, p.copy(disabledNodes = if (enabled) p.disabledNodes - id else p.disabledNodes + id))
    }
    internal suspend fun save(p: InstalledPlugin, settings: JSONObject) = lock.withLock {
        checkCurrent(p)
        commit(p.id, p.copy(settings = p.manifest.preferences(settings)))
    }
    internal suspend fun selfCheck(p: InstalledPlugin) = lock.withLock { checkCurrent(p); verify(p) }
    internal suspend fun rollback(p: InstalledPlugin) = lock.withLock {
        checkCurrent(p)
        val previous = requireNotNull(p.previous)
        require(previous.manifest.id == p.id)
        previous.manifest.checkInstall(BuildConfig.VERSION_NAME, false)
        withContext(Dispatchers.IO) { previous.verify(::checkPluginImage) }
        commit(p.id, InstalledPlugin(previous, p.build, settings = previous.manifest.preferences(p.settings, true)), true)
    }
    internal suspend fun uninstall(p: InstalledPlugin) = lock.withLock {
        checkCurrent(p)
        commit(p.id, null, true)
        withContext(NonCancellable + Dispatchers.IO) {
            disk.remove(p.build)
            p.previous?.let { disk.remove(it) }
            disk.clearData(p.id)
        }
    }
    internal suspend fun contribute(p: InstalledPlugin, group: String, pack: JSONObject, includeWallpaper: Boolean = true) = lock.withLock {
        checkCurrent(p)
        require(p.enabled && p.verified && p.manifest.json.pluginItems(group).any { it === pack })
        when (group) {
            "language_packs" -> app.put("language", "plugin:" + p.id + "/" + pack.getString("locale"))
            "icon_packs" -> app.put("pluginIconPack", p.id + "/" + pack.getString("id"))
            "ai_configs", "skill_packs" -> importPluginAi(app, p.id, pack.copyJson())
            "themes" -> {
                val wallpaper = pack.optJSONObject("wallpaper")?.getString("path")?.takeIf { includeWallpaper }?.let { path ->
                    withContext(Dispatchers.IO) {
                        val data = p.build.asset(path).inputStream().use { it.pluginBytes(pluginFileLimit) }
                        checkPluginImage(path, data, true)
                        val dir = File(app.context.filesDir, "wallpapers").apply { mkdirs() }
                        File(dir, data.pluginDigest() + "." + path.substringAfterLast('.')).apply { writeBytes(data) }
                    }
                }
                checkCurrent(p)
                val changes = pluginThemeSettings(pack.getJSONObject("values"))
                app.putSettings(if (wallpaper == null) changes else changes + ("backgroundImage" to wallpaper.path))
            }
            else -> error("Unknown contribution")
        }
    }
    fun nodes(): List<NodeSpec> = active.flatMap { plugin ->
        plugin.manifest.nodes.filter { it.getString("id") !in plugin.disabledNodes }.map { definition ->
            val name = definition.pluginLabel("name", locale)
            NodeSpec("plugin", name, name, plugin.manifest.params(definition, plugin.settings))
        }
    }
    internal fun resolve(params: JSONObject): Pair<InstalledPlugin, JSONObject>? {
        val ref = params.optJSONObject("_plugin") ?: return null
        val p = records[ref.optString("id")] ?: return null
        val key = ref.optString("node")
        if (!feature || !p.manifest.supported || !p.verified || !p.enabled || key in p.disabledNodes || ref.opt("version") != p.manifest.version ||
            ref.opt("schema_version") != 1) return null
        return p to (p.manifest.nodes.firstOrNull { it.getString("id") == key } ?: return null)
    }
    internal suspend fun fields(p: InstalledPlugin, node: JSONObject): List<JSONObject> {
        val source = app.active
        val language = locale
        return withContext(Dispatchers.IO) { runtime.editor(p, node, language, source) }
    }
    suspend fun execute(
        node: JSONObject, input: String, output: String, requestId: String,
        onEvent: (JSONObject) -> Unit, wait: suspend (copying: Boolean) -> Unit,
    ): JSONObject {
        // A restored queue can be the first consumer when preloading is off.
        if (loading) snapshotFlow { loading }.first { !it }
        val params = node.getJSONObject("params")
        val (p, definition) = checkNotNull(resolve(params)) { "插件节点未启用或版本不匹配 / Plugin node unavailable or outdated" }
        val snapshot = params.getJSONObject("_plugin").getJSONObject("snapshot")
        val saved = normalizedPluginNode(snapshot)
        require(listOf("id", "IO", "input_types", "output_type", "IsLogic", "connection_rules", "category", "output_policy", "host_action", "editor").all {
            pluginEqual(saved.opt(it), definition.opt(it))
        }) { "节点连接规则已改变，请重新添加 / Reinsert the plugin node" }
        val epoch = generation
        val lang = locale
        return withContext(Dispatchers.IO) {
            runtime.execute(p, definition, lang, node, File(input), File(output), requestId, onEvent,
                checkLive = {
                    check(feature && generation == epoch && records[p.id] === p) { "插件已停用或改变 / Plugin disabled or changed" }
                    records.checkDependencies(p)
                }, wait = wait)
        }
    }
}
