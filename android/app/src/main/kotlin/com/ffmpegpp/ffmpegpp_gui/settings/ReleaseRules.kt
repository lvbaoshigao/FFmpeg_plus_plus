package com.ffmpegpp.ffmpegpp_gui

import java.net.URI

internal const val REPOSITORY_WEB = "https://github.com/lvbaoshigao/FFmpeg_plus_plus"
internal const val LANZOU_ANDROID = "https://wwbrq.lanzouv.com/b002w51tof"

internal data class MobileRelease(
    val tag: String,
    val page: String,
    val notes: String = "",
    val beta: Boolean = false,
    val apkName: String = "",
    val download: String? = null,
    val digest: String? = null,
    val checksum: String? = null,
) {
    val version = ReleaseVersion.parse(tag)
    val lanZou get() = page == LANZOU_ANDROID
}

internal fun eligibleRelease(releases: List<MobileRelease>, beta: Boolean): MobileRelease? =
    releases.filter { it.version != null && (beta || !it.beta && it.version.pre.isEmpty()) }
        .maxByOrNull { requireNotNull(it.version) }

/** Keep the advertised mirror version. GitHub only supplies release notes for that exact tag. */
internal fun mirrorRelease(html: String, github: List<MobileRelease>, beta: Boolean): MobileRelease? {
    val label = Regex("""<span\b[^>]*\bid\s*=\s*["']filename["'][^>]*>([^<]+)</span>""", RegexOption.IGNORE_CASE)
        .find(html)?.groupValues?.get(1) ?: return null
    val tag = Regex("""[vV]?\d+\.\d+\.\d+(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?""")
        .find(label)?.value ?: return null
    val version = ReleaseVersion.parse(tag) ?: return null
    val match = github.firstOrNull { it.version?.compareTo(version) == 0 }
    if (!beta && (match?.beta == true || version.pre.isNotEmpty())) return null
    return MobileRelease(tag, LANZOU_ANDROID, match?.notes.orEmpty())
}

internal fun githubUrl(raw: String): String? = runCatching {
    val uri = URI(raw)
    raw.takeIf { uri.scheme == "https" && uri.host == "github.com" && uri.userInfo == null &&
        uri.port == -1 && uri.path.startsWith("/lvbaoshigao/FFmpeg_plus_plus/releases/") }
}.getOrNull()

internal fun releaseChecksum(text: String): String? = Regex("""\b[0-9a-fA-F]{64}\b""").find(text)?.value?.lowercase()
