package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID

internal class PluginPackage(val manifest: PluginManifest, val files: Map<String, ByteArray>, val digest: String, val size: Int)

internal class PluginBuild(val manifest: PluginManifest, val directory: File, val hash: String?) {
    fun json(): JSONObject = JSONObject().put("directory", directory.name).put("manifest", manifest.json).put("module_sha256", hash)
    fun asset(path: String): File = privateChild(directory, pluginPath(path)).also { require(it.isFile) }
    fun checkModule(): File {
        val file = asset(checkNotNull(manifest.module))
        require(hash != null && file.inputStream().use { it.pluginBytes(pluginFileLimit) }.pluginDigest() == hash) {
            "插件文件已改变 / Installed module has changed"
        }
        return file
    }
    fun verify(image: (String, ByteArray, Boolean) -> Unit) {
        val stored = pluginJson(asset("manifest.json").inputStream().use { it.pluginBytes(pluginJsonLimit) })
        require(pluginEqual(manifest.json, stored)) { "Installed manifest has changed" }
        var size = 0
        val files = manifest.assets.associateWith { path ->
            asset(path).inputStream().use { it.pluginBytes(pluginFileLimit) }.also {
                size += it.size
                require(size <= 32 shl 20)
                if (path == manifest.module) require(it.pluginDigest() == hash) { "Installed module has changed" }
            }
        }
        manifest.checkFiles(files, image)
    }
}

internal data class InstalledPlugin(
    val build: PluginBuild,
    val previous: PluginBuild? = null,
    val enabled: Boolean = false,
    val grants: Set<String> = emptySet(),
    val disabledNodes: Set<String> = emptySet(),
    val settings: JSONObject = build.manifest.preferences(JSONObject()),
    val issue: String? = null,
    val verified: Boolean = false,
) {
    val manifest get() = build.manifest
    val id get() = manifest.id
    fun disabled(reason: String? = null) = copy(enabled = false, grants = emptySet(), issue = reason, verified = false)
    fun json(): JSONObject = JSONObject().put("version", build.json()).put("previous", previous?.json())
        .put("enabled", enabled).put("granted_permissions", JSONArray(grants.sorted()))
        .put("disabled_nodes", JSONArray(disabledNodes.sorted())).put("settings", settings).put("last_error", issue)
}

internal fun Map<String, InstalledPlugin>.changePlugin(id: String, item: InstalledPlugin?, invalidate: Boolean): Map<String, InstalledPlugin> {
    val next = toMutableMap()
    if (item == null) next.remove(id) else next[id] = item
    if (invalidate) {
        val affected = mutableSetOf(id)
        do {
            val oldCount = affected.size
            for (p in next.values) if (p.id !in affected && p.manifest.dependencies.keys.any { it in affected }) {
                affected += p.id
                next[p.id] = p.disabled("依赖已变化，请重新启用 / Dependency changed. Enable again.")
            }
        } while (oldCount != affected.size)
    }
    return next
}

internal fun Map<String, InstalledPlugin>.checkDependencies(plugin: InstalledPlugin) {
    for ((id, range) in plugin.manifest.dependencies) {
        val dep = get(id)
        require(dep != null && dep.enabled && dep.verified && dep.manifest.semVer.matches(range)) {
            "需先启用依赖 / Enable dependency: $id $range"
        }
    }
}

private fun privateChild(root: File, relative: String): File {
    require(!Files.isSymbolicLink(root.toPath()))
    val file = File(root, relative)
    require(file.canonicalFile == file.absoluteFile && file.path.startsWith(root.path + File.separator) &&
        !Files.isSymbolicLink(file.toPath())) { "Unsafe storage path" }
    return file
}

private fun File.replaceBytes(bytes: ByteArray, checkActive: () -> Unit = {}) {
    val tmp = File.createTempFile("writing-", ".tmp", parentFile)
    try {
        tmp.outputStream().use { stream -> stream.write(bytes); stream.fd.sync() }
        checkActive()
        Files.move(tmp.toPath(), toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
    } finally { tmp.delete() }
}

private fun removePluginTree(root: File) {
    require(!Files.isSymbolicLink(root.toPath()))
    if (root.isDirectory) root.listFiles()?.forEach(::removePluginTree)
    root.delete()
}

/** Registry layout is shared with the original host. A failed registry read
 * never permits an automatic write of a new, empty installation list. */
internal class PluginDisk(private val filesDir: File, private val schemas: PluginSchemas,
                          private val image: (String, ByteArray, Boolean) -> Unit) {
    val root = privateChild(filesDir.canonicalFile, "plugins")
    private val packages get() = privateChild(root, "packages")
    private val data get() = privateChild(root, "data")
    private val staging get() = privateChild(root, "staging")
    private val registry get() = privateChild(root, "registry.json")
    private var readable = false
    fun load(): Map<String, InstalledPlugin> {
        readable = false
        root.mkdirs()
        listOf(packages, staging, data).forEach { it.mkdirs(); require(it.isDirectory) }
        val fallback = privateChild(root, "registry.previous.json")
        if (!registry.exists() && fallback.exists()) check(fallback.renameTo(registry))
        val records = linkedMapOf<String, InstalledPlugin>()
        val directories = mutableSetOf<String>()
        fun build(json: JSONObject): PluginBuild {
            val directory = json.getString("directory")
            require(directory.matches(Regex("v_[0-9a-f-]{36}")) && directories.add(directory))
            val manifest = PluginManifest(json.getJSONObject("manifest"), schemas)
            return PluginBuild(manifest, privateChild(packages, directory), json.optString("module_sha256").ifEmpty { null })
        }
        if (registry.exists()) {
            val json = pluginJson(registry.inputStream().use { it.pluginBytes(8 shl 20) }) as JSONObject
            require(json.get("format_version") == 1 && json.getJSONArray("plugins").length() <= 256)
            for (entry in json.pluginItems("plugins")) {
                val current = build(entry.getJSONObject("version"))
                val previous = entry.optJSONObject("previous")?.let(::build)
                val manifest = current.manifest
                val enabled = entry.get("enabled") == true
                val grants = entry.pluginStrings("granted_permissions").toSet()
                require(manifest.grants.containsAll(grants) && (previous == null || previous.manifest.id == manifest.id))
                val plugin = InstalledPlugin(current, previous, enabled, if (enabled) grants else emptySet(),
                    entry.pluginStrings("disabled_nodes").toSet(), manifest.preferences(entry.optJSONObject("settings") ?: JSONObject(), true),
                    entry.optString("last_error").ifEmpty { null })
                require(records.put(plugin.id, plugin) == null)
            }
        }
        readable = true
        return records
    }
    fun commit(next: Map<String, InstalledPlugin>) {
        check(readable) { "Plugin registry is unavailable" }
        require(next.size <= 256)
        val bytes = JSONObject().put("format_version", 1).put("plugins", JSONArray(next.values.map { it.json() }))
            .toString().toByteArray()
        require(bytes.size <= 8 shl 20) { "Plugin registry full" }
        registry.replaceBytes(bytes)
    }
    fun inspect(bytes: ByteArray, expected: MarketModule? = null,
                text: (String, String) -> String = { _, en -> en }, log: (String) -> Unit = {}): PluginPackage {
        log(text("检查压缩包结构和大小", "Checking archive") + " · " + bytes.size + " B")
        val files = readPluginZip(bytes)
        log(text("解压校验通过", "Archive verified") + " · " + files.size + text(" 个文件", " files") + " · " + files.values.sumOf { it.size } + " B")
        log(text("校验清单、接口与目标系统", "Checking manifest, API and platforms"))
        val manifest = PluginManifest(pluginJson(files.getValue("manifest.json")) as JSONObject, schemas)
        expected?.verify(manifest)
        log(manifest.id + " @ " + manifest.version + " · API 1 · " + manifest.json.getString("app_version").take(128).replace(Regex("[\\r\\n]"), " ") +
            " · " + manifest.platforms.ifEmpty { listOf(text("全部系统", "All platforms")) }.joinToString())
        log(text("校验模块和声明资源", "Checking declared assets") + " · " + manifest.assets.size)
        manifest.checkFiles(files, image)
        log(listOf(text("节点", "Nodes") + " " + manifest.nodes.size,
            text("主题", "Themes") + " " + manifest.json.pluginItems("themes").size,
            text("语言", "Languages") + " " + manifest.json.pluginItems("language_packs").size,
            text("设置", "Settings") + " " + manifest.settings.size,
            text("权限", "Permissions") + " " + manifest.grants.size,
            text("依赖", "Dependencies") + " " + manifest.dependencies.size).joinToString(" · "))
        log(text("校验通过，等待确认安装", "Validation complete, awaiting confirmation"))
        return PluginPackage(manifest, files, bytes.pluginDigest(), bytes.size)
    }
    fun stage(pkg: PluginPackage): PluginBuild {
        val key = UUID.randomUUID().toString()
        val temp = privateChild(staging, "s_$key")
        val target = privateChild(packages, "v_$key")
        check(temp.mkdir())
        try {
            for ((path, bytes) in pkg.files) {
                val file = privateChild(temp, pluginPath(path))
                file.parentFile!!.mkdirs()
                file.outputStream().use { it.write(bytes); it.fd.sync() }
            }
            val hash = pkg.manifest.module?.let { pkg.files.getValue(it).pluginDigest() }
            check(temp.renameTo(target)) { "Cannot publish staged package" }
            return PluginBuild(pkg.manifest, target, hash)
        } finally { if (temp.exists()) removePluginTree(temp) }
    }
    fun remove(build: PluginBuild) {
        require(build.directory.parentFile == packages && build.directory.name.matches(Regex("v_[0-9a-f-]{36}")))
        removePluginTree(build.directory)
    }
    private fun dataDir(id: String) = privateChild(data, id.toByteArray().pluginDigest())
    @Synchronized fun clearData(id: String) = removePluginTree(dataDir(id))
    @Synchronized fun readData(id: String, path: String) = privateChild(dataDir(id), pluginPath(path))
        .inputStream().use { it.pluginBytes(pluginIoLimit) }
    @Synchronized fun writeData(id: String, path: String, bytes: ByteArray, checkActive: () -> Unit) {
        require(bytes.size <= pluginIoLimit)
        checkActive()
        val folder = dataDir(id)
        val file = privateChild(folder, pluginPath(path))
        var count = 0
        var size = bytes.size.toLong()
        folder.walkTopDown().onEnter { require(!Files.isSymbolicLink(it.toPath())); true }.forEach {
            require(!Files.isSymbolicLink(it.toPath()))
            if (it.isFile && it != file) { size += it.length(); count++ }
        }
        require(count < 256 && size <= 16 shl 20) { "Plugin storage quota exceeded" }
        file.parentFile!!.mkdirs()
        file.replaceBytes(bytes, checkActive)
    }
}
