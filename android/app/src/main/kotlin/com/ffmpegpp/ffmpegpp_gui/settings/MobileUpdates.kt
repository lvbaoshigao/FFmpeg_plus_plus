package com.ffmpegpp.ffmpegpp_gui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import org.json.JSONArray
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

private const val RELEASES_API = "https://api.github.com/repos/lvbaoshigao/FFmpeg_plus_plus/releases"
private const val APK_LIMIT = 1024L * 1024 * 1024
private const val MIRROR_CODE = "davc"

/** The same prompt survives tab changes, rotating the device, or opening system settings. */
private object Updates {
    var request: Job? = null
    var checking by mutableStateOf(false)
    var foreground by mutableStateOf(false)
    var release by mutableStateOf<MobileRelease?>(null)
    var error by mutableStateOf("")
    var progress by mutableStateOf<Float?>(null)
    var apk by mutableStateOf<File?>(null)
    var verified by mutableStateOf(false)
}

private fun <T> httpsRead(url: String, block: (HttpsURLConnection) -> T): T {
    var address = URL(url)
    repeat(6) {
        require(address.protocol == "https" && address.userInfo == null)
        val connection = address.openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 12_000
            connection.readTimeout = 15_000
            connection.setRequestProperty("User-Agent", "FFmpeg++-Android/" + BuildConfig.VERSION_NAME)
            connection.setRequestProperty("Accept-Encoding", "identity")
            val code = connection.responseCode
            when (code) {
                200 -> return block(connection)
                301, 302, 303, 307, 308 -> address = URL(address, checkNotNull(connection.getHeaderField("Location")))
                else -> error("HTTP $code")
            }
        } finally { connection.disconnect() }
    }
    error("Too many redirects")
}

private fun metadata(url: String, limit: Int = 2 shl 20): Pair<String, Boolean> = httpsRead(url) { conn ->
    val bytes = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    conn.inputStream.use { input ->
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            check(bytes.size() + count <= limit) { "Release metadata exceeds limit" }
            bytes.write(buffer, 0, count)
        }
    }
    bytes.toString("UTF-8") to (conn.getHeaderField("Link")?.contains("rel=\"next\"") == true)
}

private suspend fun githubReleases(): List<MobileRelease> {
    val releases = mutableListOf<MobileRelease>()
    for (page in 1..5) {
        currentCoroutineContext().ensureActive()
        val (source, next) = metadata("$RELEASES_API?per_page=100&page=$page")
        for (entry in JSONArray(source).objects()) {
            if (entry.optBoolean("draft")) continue
            val tag = entry.optString("tag_name")
            if (ReleaseVersion.parse(tag) == null) continue
            val assets = entry.optJSONArray("assets")?.objects().orEmpty()
            val apk = assets.firstOrNull { it.optString("name").endsWith(".apk", true) &&
                githubUrl(it.optString("browser_download_url")) != null }
            val name = apk?.optString("name").orEmpty()
            val checksum = assets.firstOrNull { it.optString("name") == "$name.sha256" }
            releases += MobileRelease(tag, githubUrl(entry.optString("html_url")) ?: "$REPOSITORY_WEB/releases/tag/$tag",
                entry.optString("body").take(65536), entry.optBoolean("prerelease"), name,
                apk?.let { githubUrl(it.optString("browser_download_url")) },
                apk?.let { releaseChecksum(it.optString("digest")) },
                checksum?.let { githubUrl(it.optString("browser_download_url")) })
        }
        if (!next) return releases
    }
    error("Too many release pages")
}

private suspend fun queryUpdates(source: String, preferMirror: Boolean, beta: Boolean): MobileRelease? = supervisorScope {
    val github = async { githubReleases() }
    suspend fun fromGithub() = eligibleRelease(github.await(), beta)
    suspend fun mirror(): MobileRelease {
        val text = metadata(LANZOU_ANDROID).first
        val notes = try { github.await() } catch (e: CancellationException) { throw e } catch (_: Exception) { emptyList() }
        return checkNotNull(mirrorRelease(text, notes, beta)) { "No eligible Lanzou release" }
    }
    when (source) {
        "github" -> fromGithub()
        "lanzou" -> mirror()
        else -> try {
            if (preferMirror) mirror() else fromGithub()
        } catch (e: CancellationException) { throw e } catch (_: Exception) {
            if (preferMirror) fromGithub() else mirror()
        }
    }
}

fun checkUpdates(app: MobileApp, silent: Boolean) {
    if (Updates.checking) {
        if (!silent) Updates.foreground = true
        return
    }
    if (Updates.progress != null) return
    val source = app.settings.optString("updateSource", "automatic")
    val beta = app.settings.optBoolean("receiveBetaUpdates")
    val preferMirror = app.zh
    Updates.checking = true
    Updates.foreground = !silent
    Updates.release = null
    Updates.error = ""
    Updates.apk = null
    Updates.request = app.scope.launch {
        try {
            val found = withContext(Dispatchers.IO) { queryUpdates(source, preferMirror, beta) }
            if (found != null && isReleaseNewer(found.tag, BuildConfig.VERSION_NAME)) Updates.release = found
            else if (Updates.foreground) app.toast(app.t("已是最新版本", "You're up to date"))
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            app.log(e.message.orEmpty(), "warning", "updates")
            if (Updates.foreground) Updates.error = app.t("检查更新失败", "Update check failed") + " · " + e.message.orEmpty()
        } finally { Updates.checking = false }
    }
}

private suspend fun downloadApk(app: MobileApp, release: MobileRelease): Pair<File, Boolean> = withContext(Dispatchers.IO) {
    val download = checkNotNull(release.download)
    val hash = release.digest ?: release.checksum?.let { url ->
        checkNotNull(releaseChecksum(metadata(url, 64 * 1024).first)) { app.t("无法解析发布方校验值", "Invalid publisher checksum") }
    }
    val directory = File(app.context.cacheDir, "updates").apply { mkdirs() }
    val target = File(directory, uid() + "-" + safeUpdateFileName(release.apkName))
    val digest = MessageDigest.getInstance("SHA-256")
    val scope = currentCoroutineContext()
    try {
        httpsRead(download) { conn ->
            val total = conn.contentLengthLong
            require(total <= APK_LIMIT) { app.t("安装包过大", "Package exceeds size limit") }
            var count = 0L
            var last = 0L
            conn.inputStream.use { input ->
                target.outputStream().buffered().use { output ->
                    val bytes = ByteArray(64 * 1024)
                    while (true) {
                        scope.ensureActive()
                        val size = input.read(bytes)
                        if (size < 0) break
                        count += size
                        check(count <= APK_LIMIT) { app.t("安装包过大", "Package exceeds size limit") }
                        digest.update(bytes, 0, size)
                        output.write(bytes, 0, size)
                        if (total > 0 && count - last > 256 * 1024) {
                            last = count
                            val fraction = (count.toFloat() / total).coerceIn(0f, 1f)
                            app.scope.launch { if (scope.isActive && Updates.progress != null) Updates.progress = fraction }
                        }
                    }
                }
            }
            check(count > 0 && (total < 0 || total == count)) { app.t("下载不完整", "Incomplete download") }
        }
        scope.ensureActive()
        val computed = digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
        check(hash == null || computed == hash) { app.t("SHA-256 校验失败，安装包已删除", "SHA-256 mismatch. Package deleted.") }
        @Suppress("DEPRECATION")
        val info = app.context.packageManager.getPackageArchiveInfo(target.path, 0)
        check(info?.packageName == app.context.packageName && compareReleaseVersions(info.versionName.orEmpty(), release.tag) == 0) {
            app.t("安装包或版本与发布信息不符", "Package or version doesn't match this release")
        }
        target to (hash != null)
    } catch (e: Throwable) {
        target.delete()
        throw e
    }
}

private fun startDownload(app: MobileApp, release: MobileRelease) {
    Updates.progress = -1f
    Updates.error = ""
    Updates.request = app.scope.launch {
        try {
            val (file, verified) = downloadApk(app, release)
            Updates.apk = file
            Updates.verified = verified
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            Updates.error = app.t("下载失败", "Download failed") + " · " + e.message.orEmpty()
            app.log(Updates.error, "error", "updates")
        } finally { Updates.progress = null }
    }
}

@Composable
fun UpdatePrompt(app: MobileApp) {
    val release = Updates.release
    val progress = Updates.progress
    val checking = Updates.checking && Updates.foreground
    val apk = Updates.apk
    if (release == null && !checking && Updates.error.isEmpty()) return
    fun close() {
        Updates.foreground = false
        Updates.request?.cancel()
        Updates.release = null
        Updates.error = ""
    }
    AlertDialog(onDismissRequest = ::close, containerColor = glassDialogContainerColor(), title = { Text(when {
        checking -> app.t("正在检查更新", "Checking for updates")
        release == null -> app.t("检查更新失败", "Update check failed")
        else -> "FFmpeg++ " + release.tag
    }) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (checking || progress != null && progress < 0f) AppLinearProgressIndicator(Modifier.fillMaxWidth())
            if (progress != null && progress >= 0f) {
                LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                Text(app.t("已下载", "Downloaded") + " " + (progress * 100).toInt() + "%")
            }
            if (Updates.error.isNotEmpty()) Text(Updates.error, color = MaterialTheme.colorScheme.error)
            if (apk != null) Text(if (Updates.verified) app.t("已通过 SHA-256 校验", "SHA-256 verified") else
                app.t("发布方未提供 SHA-256，仅检查了包名和版本。请确认来源可信后再安装。",
                    "No publisher SHA-256 was provided. Only package name and version were checked. Install only if you trust the source."))
            if (release != null) {
                Text(app.t("当前版本 ", "Installed ") + BuildConfig.VERSION_NAME + " · " +
                    if (release.lanZou) app.t("蓝奏云", "Lanzou") else "GitHub")
                if (release.lanZou) TextButton(onClick = {
                    app.context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("Lanzou", MIRROR_CODE))
                    app.toast(app.t("提取码已复制", "Access code copied"))
                }) { Text(app.t("复制提取码 ", "Copy access code ") + MIRROR_CODE) }
                if (release.download != null) TextButton(onClick = { app.openUrl(release.page) }) {
                    Text(app.t("在浏览器中查看发布页", "View release in browser"))
                }
                if (release.notes.isNotBlank()) SelectionContainer { Text(release.notes) }
            } else if (!checking) TextButton(onClick = { app.openUrl("$REPOSITORY_WEB/releases") }) {
                Text(app.t("打开发布页", "Open releases"))
            }
        }
    }, confirmButton = {
        if (!checking && progress == null) when {
            release == null -> TextButton(onClick = { checkUpdates(app, false) }) { Text(app.t("重试", "Retry")) }
            apk != null -> TextButton(onClick = {
                app.runJob {
                    if (app.context.packageManager.canRequestPackageInstalls()) app.open(apk) else {
                        app.toast(app.t("允许安装后，请再次点安装。", "Allow installation, then tap Install again."))
                        app.context.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:" + app.context.packageName)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                }
            }) { Text(app.t("安装", "Install")) }
            release.download != null -> TextButton(onClick = { startDownload(app, release) }) { Text(app.t("下载 APK", "Download APK")) }
            else -> TextButton(onClick = { app.openUrl(release.page) }) { Text(app.t("打开下载页", "Open download page")) }
        }
    }, dismissButton = { TextButton(onClick = ::close) {
        Text(if (checking || progress != null) app.t("取消", "Cancel") else app.t("关闭", "Close"))
    } })
}
