package com.ffmpegpp.ffmpegpp_gui

import java.io.ByteArrayOutputStream
import java.io.File
import java.net.ProxySelector
import java.net.URI
import java.net.URLEncoder
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import javax.net.ssl.HttpsURLConnection
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

private const val defaultSource = "https://github.com/lvbaoshigao/FPP_Plugin"
private val repoName = Regex("/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
private fun marketUrl(value: String) = pluginHttps(value).also {
    require(it.port in setOf(-1, 443) && it.path.split('/').none { name -> name == "." || name == ".." }) { "Invalid market URL" }
}
internal class PluginSource(location: String = defaultSource, val ref: String = "main") {
    val github: String?
    val url: String
    init {
        val uri = marketUrl(location.trim())
        require(uri.rawQuery == null && uri.rawPath == uri.path && uri.path.isNotEmpty() &&
            ref.matches(Regex("[a-zA-Z0-9_][a-zA-Z0-9_./-]{0,199}")) && ".." !in ref &&
            !ref.endsWith(".") && !ref.endsWith(".lock") && ref.split('/').none { it.isEmpty() || it == "." }) {
            "请检查仓库和分支 / Invalid source or ref"
        }
        if (uri.host.equals("github.com", true)) {
            val path = uri.path.trimEnd('/').lowercase().removeSuffix(".git")
            require(repoName.matches(path) && path.split('/').none { it == "." || it == ".." }) { "Expected a GitHub repository URL" }
            github = path.drop(1)
            url = if (path == URI(defaultSource).path.lowercase()) defaultSource else "https://github.com$path"
        } else {
            require(uri.path.endsWith("/repo.json")) { "自定义源必须指向 repo.json / Provide an HTTPS repo.json URL" }
            github = null
            url = "https://" + uri.host.lowercase() + uri.path
        }
    }
    val key get() = "$url@$ref"
    val hash get() = key.toByteArray().pluginDigest()
    val builtin get() = url == defaultSource && ref == "main"
    fun json() = JSONObject().put("location", url).put("ref", ref)
}

internal class MarketModule(val json: JSONObject) {
    val id = json.pluginText("id")
    val name = json.pluginText("name", 120)
    val summary = json.pluginText("summary", 500)
    val author = json.getJSONObject("author").pluginText("name", 120)
    val version = json.pluginText("version")
    val semVer = PluginVersion(version)
    val license = json.pluginText("license")
    val appVersion = json.pluginText("app_version", 256)
    val tags = json.getJSONArray("tags").pluginValues().map { it as String }
    private val source = json.getJSONObject("source")
    val repo = marketUrl(source.pluginText("repo", 2048))
    val commit = source.pluginText("commit", 64)
    val path = source.pluginText("path", 240)
    val github = repo.path.removeSuffix(".git").takeIf { repo.host.equals("github.com", true) && repoName.matches(it) }?.drop(1)
    init {
        json.pluginOnly("id", "name", "summary", "author", "version", "license", "app_version", "api_version", "schema_version",
            "tags", "source", "homepage", "issues", "submodule")
        source.pluginOnly("repo", "commit", "path")
        json.getJSONObject("author").apply { pluginOnly("name", "url"); if (has("url")) marketUrl(pluginText("url", 2048)) }
        for (key in listOf("homepage", "issues")) if (json.has(key)) marketUrl(json.pluginText(key, 2048))
        require(pluginIdPattern.matches(pluginPath(id)) && json.get("schema_version") == 1 &&
            json.get("api_version") is Int && json.getInt("api_version") >= 1 &&
            (!json.has("submodule") || json.get("submodule") == "modules/$id"))
        semVer.matches(appVersion)
        require(tags.size <= 10 && tags.distinct().size == tags.size && tags.all { it.matches(Regex("[a-z][a-z0-9-]{0,31}")) })
        require(repo.rawQuery == null && repo.rawPath.matches(Regex("/[a-zA-Z0-9._~/-]+[.]git")) && "//" !in repo.path)
        require(commit.matches(Regex("[0-9a-f]{40}([0-9a-f]{24})?")))
        if (path != ".") require(pluginPath(path).split('/').all { it.first().isLetterOrDigit() || it.startsWith('_') })
    }
    fun compatible(host: String) = json.getInt("api_version") == 1 && PluginVersion(host).matches(appVersion)
    fun verify(manifest: PluginManifest) {
        require(manifest.id == id && manifest.version == version && manifest.json.get("app_version") == appVersion &&
            manifest.json.get("api_version") == json.get("api_version")) { "安装包与市场条目不一致 / Package identity mismatch" }
    }
}

internal class PluginCatalog(val source: PluginSource, descriptor: JSONObject, index: JSONObject,
                             val fetched: Long, val warning: String? = null) {
    val id = descriptor.pluginText("id")
    val name = descriptor.pluginText("name", 120)
    val description = descriptor.pluginText("description", 500)
    val modules: List<MarketModule>
    init {
        descriptor.pluginOnly("id", "schema_version", "name", "description", "homepage", "modules")
        index.pluginOnly("schema_version", "repository", "modules")
        marketUrl(descriptor.pluginText("homepage", 2048))
        require(descriptor.get("schema_version") == 1 && descriptor.get("modules") == "modules.json" &&
            pluginIdPattern.matches(id) && index.get("schema_version") == 1 && index.get("repository") == id) { "Invalid repository index" }
        require(index.getJSONArray("modules").length() <= 10000)
        modules = index.pluginItems("modules").map(::MarketModule)
        require(modules.distinctBy { it.id }.size == modules.size) { "Duplicate plugin IDs" }
    }
}

internal fun pluginRelease(releases: List<JSONObject>, version: String): JSONObject? {
    for (tag in listOf("v$version", version)) {
        val matches = releases.filter { it.optString("tag_name") == tag && !it.optBoolean("draft") }
        require(matches.size <= 1) { "Duplicate plugin release: $tag" }
        matches.singleOrNull()?.let { return it }
    }
    return null
}

private const val indexLimit = 8 shl 20
internal class PluginMarket(private val cache: File, private val schemas: PluginSchemas,
                            private val diagnostic: (String, String) -> Unit = { _, _ -> }) {
    private suspend fun get(url: String, limit: Int, token: String?, accept: String = "application/vnd.github.raw+json",
                            nullable: Boolean = false, progress: (Int, Int) -> Unit = { _, _ -> }): ByteArray? {
        val context = currentCoroutineContext()
        val deadline = System.nanoTime() + 30_000_000_000L
        var uri = marketUrl(url)
        repeat(4) { redirect ->
            context.ensureActive()
            val started = System.nanoTime()
            val routes = runCatching { ProxySelector.getDefault()?.select(uri)?.joinToString { it.type().name } }.getOrNull() ?: "system"
            diagnostic("Source GET host=" + uri.host + " path=" + uri.path + " auth=" + (token != null) +
                " proxy_candidates=" + routes + " connect_timeout_ms=12000 read_timeout_ms=15000 redirect=" + redirect, "debug")
            val conn = uri.toURL().openConnection() as HttpsURLConnection
            try {
                conn.instanceFollowRedirects = false
                conn.useCaches = false
                conn.connectTimeout = 12000
                conn.readTimeout = 15000
                conn.setRequestProperty("User-Agent", "FFmpegPlusPlus-Marketplace/1")
                conn.setRequestProperty("Accept", accept)
                conn.setRequestProperty("Accept-Encoding", "identity")
                if (token != null) {
                    require(uri.host == "api.github.com")
                    conn.setRequestProperty("Authorization", "Bearer $token")
                }
                val code = conn.responseCode
                diagnostic("Source response host=" + uri.host + " HTTP=" + code + " proxy=" + conn.usingProxy() +
                    " elapsed_ms=" + (System.nanoTime() - started) / 1_000_000, if (code >= 400) "warn" else "info")
                if (code in listOf(301, 302, 303, 307, 308)) {
                    require(token == null) { "Unexpected authenticated redirect" }
                    uri = marketUrl(uri.resolve(checkNotNull(conn.getHeaderField("Location"))).toString())
                    return@repeat
                }
                if (nullable && code == 404) return null
                check(code == 200) { "HTTP $code · " + uri.host + " · " + when (code) {
                    401 -> "认证失败 / Authentication failed"
                    403 -> "权限不足或接口限流 / Access denied or rate limited"
                    404 -> "仓库、分支或文件不存在，私有仓库可能需要授权 / Missing resource or private repository"
                    407 -> "代理需要认证 / Proxy authentication required"
                    429 -> "请求过于频繁 / Too many requests"
                    else -> "请检查请求日志 / See request logs"
                } }
                val total = conn.contentLengthLong
                require(total <= limit) { "Download exceeds size limit" }
                val bytes = conn.inputStream.use { input -> input.pluginBytes(limit) { received ->
                    context.ensureActive()
                    check(System.nanoTime() < deadline) { "Download timed out" }
                    progress(received, total.toInt())
                } }
                require(total < 0 || total == bytes.size.toLong()) { "下载不完整 / Incomplete download" }
                diagnostic("Source completed host=" + uri.host + " bytes=" + bytes.size +
                    " elapsed_ms=" + (System.nanoTime() - started) / 1_000_000, "debug")
                return bytes
            } catch (e: CancellationException) {
                diagnostic("Source request cancelled host=" + uri.host, "debug")
                throw e
            } catch (e: Exception) {
                diagnostic("Source failed host=" + uri.host + " type=" + e.javaClass.simpleName +
                    " elapsed_ms=" + (System.nanoTime() - started) / 1_000_000, "error")
                throw e
            } finally { conn.disconnect() }
        }
        error("Too many redirects")
    }
    private fun contents(repo: String, ref: String, name: String, token: String?) =
        if (token == null) "https://raw.githubusercontent.com/$repo/$ref/$name"
        else "https://api.github.com/repos/$repo/contents/$name?ref=" + URLEncoder.encode(ref, "UTF-8")

    fun removeCache(source: PluginSource) {
        val prefix = source.hash + "-"
        cache.listFiles()?.filter { it.isFile && it.name.startsWith(prefix) }?.forEach { it.delete() }
    }
    suspend fun catalog(source: PluginSource, token: String?): PluginCatalog {
        // Never serve previously authenticated results to another credential or a public request.
        val identity = token?.toByteArray()?.pluginDigest() ?: "public"
        val file = File(cache, source.hash + "-" + identity)
        val old = runCatching {
            if (file.isFile && file.length() <= 24 shl 20) JSONObject(file.readText()) else null
        }.getOrNull()
        fun url(path: String) = source.github?.let { contents(it, source.ref, path, token) }
            ?: URI(source.url).resolve(path).toString()
        try {
            suspend fun document(name: String): ByteArray {
                val raw = get(url(name), indexLimit, token, nullable = source.github != null && token == null)
                if (raw != null) return raw
                diagnostic("Raw source returned HTTP 404, retrying the same file and ref through GitHub Contents API", "info")
                return get(contents(checkNotNull(source.github), source.ref, name, ""), indexLimit, null)!!
            }
            val repo = pluginJson(document("repo.json")) as JSONObject
            if (old != null) require(old.getJSONObject("repo").getString("id") == repo.getString("id")) { "Repository identity changed" }
            val index = pluginJson(document("modules.json")) as JSONObject
            val now = System.currentTimeMillis()
            val result = PluginCatalog(source, repo, index, now)
            currentCoroutineContext().ensureActive()
            runCatching {
                cache.mkdirs()
                val tmp = File.createTempFile("catalog", ".tmp", cache)
                try {
                    tmp.writeText(JSONObject().put("repo", repo).put("index", index).put("time", now).toString())
                    Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
                } finally { tmp.delete() }
            }
            return result
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            if (old == null) throw e
            return PluginCatalog(source, old.getJSONObject("repo"), old.getJSONObject("index"), old.getLong("time"), e.message ?: "Offline")
        }
    }

    suspend fun download(module: MarketModule, token: String?, progress: (Int, Int) -> Unit): ByteArray {
        val repo = module.github ?: error("仅提供源码 / Source only")
        val base = "https://api.github.com/repos/$repo/releases"
        val version = module.version
        val tags = listOf("v$version", version)
        var release: JSONObject? = null
        for (tag in tags) {
            val bytes = get("$base/tags/$tag", indexLimit, token, "application/vnd.github+json", nullable = true) ?: continue
            val result = pluginJson(bytes) as JSONObject
            require(result.getString("tag_name") in tags && !result.optBoolean("draft"))
            release = result
            break
        }
        if (release == null) {
            get("$base?per_page=100", indexLimit, token, "application/vnd.github+json", nullable = true)?.let { bytes ->
                val releases = (pluginJson(bytes) as JSONArray).pluginValues().map { it as JSONObject }
                require(releases.size <= 100)
                release = pluginRelease(releases, version)
            }
        }
        val assets = release?.pluginItems("assets").orEmpty()
        require(assets.size <= 1000 && assets.distinctBy { it.pluginText("name", 240) }.size == assets.size)
        val packages = assets.filter { it.getString("name").endsWith(".fppplugin", true) }
        if (packages.isEmpty()) return pinned(module, repo, token, progress)
        val id = module.id
        val asset = packages.singleOrNull() ?: packages.singleOrNull { it.getString("name") in
            setOf("$id.fppplugin", "$id-$version.fppplugin", "$id-v$version.fppplugin")
        } ?: error("无法确认发布包 / Ambiguous release package")
        suspend fun fetch(item: JSONObject, limit: Int, report: (Int, Int) -> Unit = { _, _ -> }): ByteArray {
            val size = item.getLong("size")
            require(size in 1L..limit.toLong())
            val url = if (token != null) "$base/assets/" + item.getLong("id").also { require(it > 0) }
                else item.pluginText("browser_download_url", 2048).also { require(marketUrl(it).host == "github.com") }
            return get(url, limit, token, "application/octet-stream", progress = report)!!.also { require(it.size.toLong() == size) }
        }
        val bytes = fetch(asset, pluginPackageLimit, progress)
        val digest = bytes.pluginDigest()
        if (!asset.isNull("digest")) require(asset.get("digest") == "sha256:$digest") { "SHA-256 mismatch" }
        val name = asset.getString("name")
        val sidecars = setOf("$name.sha256", name.substringBeforeLast('.') + ".sha256", "sha256sums", "sha256sums.txt", "checksums.sha256")
        for (item in assets.filter { file -> sidecars.any { file.getString("name").equals(it, true) } }) {
            val lines = fetch(item, 65536).decodeToString().lines().map { it.trim() }.filter { it.isNotEmpty() }
            val matches = lines.mapNotNull { line ->
                val parts = line.split(Regex("\\s+"), limit = 2)
                val standalone = parts.size == 1 && lines.size == 1 && !item.getString("name").equals("checksums.sha256", true)
                if (standalone || parts.getOrNull(1)?.removePrefix("*") == name) parts.first().lowercase() else null
            }
            require(matches.singleOrNull() == digest) { "SHA-256 mismatch" }
        }
        return bytes
    }

    // No build scripts, releases or dependencies from a moving branch may run here.
    private suspend fun pinned(module: MarketModule, repo: String, token: String?, progress: (Int, Int) -> Unit): ByteArray {
        val path = module.path.takeUnless { it == "." }?.plus("/").orEmpty()
        suspend fun raw(name: String, limit: Int) = get(contents(repo, module.commit, path + pluginPath(name), token),
            limit, token, nullable = true) ?: error("仓库未提供安装包或预编译模块 / No package or prebuilt module")
        val bytes = raw("manifest.json", pluginJsonLimit)
        val manifest = PluginManifest(pluginJson(bytes) as JSONObject, schemas)
        module.verify(manifest)
        val buffer = ByteArrayOutputStream()
        ZipOutputStream(buffer).use { zip ->
            var total = 0
            for (file in listOf("manifest.json") + manifest.assets) {
                val data = if (file == "manifest.json") bytes else raw(file, pluginFileLimit)
                total += data.size
                require(total <= 32 shl 20)
                zip.putNextEntry(ZipEntry(file))
                zip.write(data)
                zip.closeEntry()
                require(buffer.size() <= pluginPackageLimit)
                progress(total, -1)
            }
        }
        require(buffer.size() <= pluginPackageLimit)
        return buffer.toByteArray()
    }
}
