package com.ffmpegpp.ffmpegpp_gui

import kotlin.math.abs
import kotlin.math.roundToInt

internal fun refreshRateLabel(rate: Float?): String? {
    if (rate == null || !rate.isFinite() || rate <= 0f) return null
    val tenths = (rate * 10).roundToInt()
    return if (tenths % 10 == 0) "${tenths / 10} Hz" else "${tenths / 10}.${tenths % 10} Hz"
}

internal data class SettingSearchItem(
    val id: String,
    val section: String,
    val title: String,
    val summary: String,
    val keywords: List<String> = emptyList(),
    val alternateTitle: String = "",
    val alternateSection: String = "",
)

private val separators = Regex("""[\s_\-./:()（）·,，、;；。]+""")
private fun normalizedLabel(text: String) = text.lowercase().replace(separators, "")
private val searchAliases = listOf(
    "壁纸 背景 背景图 wallpaper background", "字号 字体大小 文字大小 fontsize textsize",
    "深色 暗色 夜间模式 dark darkmode nightmode", "主题色 强调色 配色 accent themecolor accentcolor",
    "快捷键 热键 键位 shortcuts hotkey keybinding", "自动保存 草稿 autosave draft",
    "液态玻璃 玻璃 liquidglass glass", "模糊 毛玻璃 磨砂 blur frosted",
    "预加载 预热 preload prewarm", "缓存 清缓存 cache cleanup purge",
).flatMap { group -> group.split(' ').let { words -> words.map { it to words } } }.toMap()

private fun oneEdit(first: String, second: String): Boolean {
    if (abs(first.length - second.length) > 1) return false
    val (a, b) = if (first.length <= second.length) first to second else second to first
    val at = a.indices.firstOrNull { a[it] != b[it] } ?: return a.length < b.length
    val next = at + 1
    if (a.length != b.length) return a.substring(at) == b.substring(next)
    return a.substring(next) == b.substring(next) || (next < a.length && a[next] == b[at] &&
        a[at] == b[next] && a.substring(next + 1) == b.substring(next + 1))
}

/** Each token must match. Category names are exact/alias matches only, never fuzzy. */
internal class SettingsQuery(query: String) {
    private val terms = normalizedLabel(query).let { folded ->
        if (folded in searchAliases) listOf(folded)
        else query.split(Regex("""[\s,，、;；]+""")).map(::normalizedLabel).filter(String::isNotEmpty).distinct()
    }
    val empty get() = terms.isEmpty()

    private fun match(term: String, text: String, fuzzy: Boolean = true): Pair<Int, String> {
        val value = normalizedLabel(text)
        fun rank(token: String, exact: Int, prefix: Int, inside: Int): Int = when {
            value == token -> exact
            value.startsWith(token) -> prefix
            token in value -> inside
            else -> 0
        }
        val score = rank(term, 90, 80, 70)
        if (score != 0) return score to term
        val alias = searchAliases[term]?.map { rank(it, 48, 42, 36) to it }?.maxByOrNull { it.first }
        if (alias != null && alias.first > 0) return alias
        if (fuzzy && term.length >= 4) {
            if (oneEdit(term, value)) return 20 to value
            for (word in text.lowercase().split(separators)) if (oneEdit(term, word)) return 18 to word
        }
        return 0 to ""
    }

    fun score(item: SettingSearchItem): Int {
        var total = 0
        for (term in terms) {
            var best = 0
            fun consider(text: String, bonus: Int, fuzzy: Boolean = true) {
                val score = match(term, text, fuzzy).first
                if (score > 0) best = maxOf(best, score + bonus)
            }
            consider(item.title, 12)
            consider(item.alternateTitle, 8)
            consider(item.summary, 0)
            item.keywords.forEach { consider(it, 0) }
            consider(item.section, -5, false)
            consider(item.alternateSection, -6, false)
            if (best == 0) return 0
            total += best
        }
        return total
    }

    fun evidence(item: SettingSearchItem): List<String> = terms.mapNotNull { term ->
        if (match(term, item.title).first > 0 || match(term, item.section, false).first > 0 ||
            match(term, item.summary).first > 0) return@mapNotNull null
        (item.keywords + item.alternateTitle + item.alternateSection).map { match(term, it).first to it }
            .maxByOrNull { it.first }?.takeIf { it.first > 0 }?.second
    }.distinct().take(3)

    fun highlights(label: String): List<IntRange> {
        val value = normalizedLabel(label)
        val offsets = label.indices.flatMap { at -> List(normalizedLabel(label[at].toString()).length) { at } }
        val ranges = mutableListOf<IntRange>()
        for (term in terms) {
            val token = match(term, label).second
            if (token.isEmpty()) continue
            var at = value.indexOf(token)
            while (at >= 0 && at + token.length <= offsets.size) {
                ranges += offsets[at]..offsets[at + token.length - 1]
                at = value.indexOf(token, at + token.length)
            }
        }
        val merged = mutableListOf<IntRange>()
        for (range in ranges.sortedBy { it.first }) {
            val previous = merged.lastOrNull()
            if (previous != null && range.first <= previous.last + 1) {
                merged[merged.lastIndex] = previous.first..maxOf(previous.last, range.last)
            } else merged += range
        }
        return merged
    }
}

internal fun filterSettingItems(query: SettingsQuery, items: List<SettingSearchItem>): List<SettingSearchItem> =
    if (query.empty) items else items.map { it to query.score(it) }.filter { it.second > 0 }
        .sortedByDescending { it.second }.map { it.first }

/** Semantic version comparison matching the Flutter updater's stable/prerelease ordering. */
fun compareReleaseVersions(left: String, right: String): Int {
    val l = ReleaseVersion.parse(left) ?: return if (ReleaseVersion.parse(right) == null) 0 else -1
    val r = ReleaseVersion.parse(right) ?: return 1
    return l.compareTo(r)
}

fun isReleaseNewer(remote: String, current: String): Boolean =
    compareReleaseVersions(remote, current) > 0

internal data class ReleaseVersion(val core: List<String>, val pre: List<String>) : Comparable<ReleaseVersion> {
    companion object {
        private val pattern = Regex("^[vV]?(\\d+)\\.(\\d+)\\.(\\d+)(?:-([0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?$")

        fun parse(raw: String): ReleaseVersion? {
            val match = pattern.matchEntire(raw.trim()) ?: return null
            val core = (1..3).map { match.groupValues[it] }
            if (core.any { it.length > 1 && it.startsWith('0') }) return null
            val pre = match.groupValues[4].takeIf { it.isNotEmpty() }?.split('.') ?: emptyList()
            if (pre.any { it.matches(Regex("0\\d+")) }) return null
            val normalized = if (pre.size == 1) {
                val legacy = Regex("^(alpha|beta|rc)(\\d+)$").matchEntire(pre[0])
                if (legacy != null) listOf(legacy.groupValues[1], legacy.groupValues[2].trimStart('0').ifEmpty { "0" }) else pre
            } else pre
            return ReleaseVersion(core, normalized)
        }
    }

    private fun compareDigits(a: String, b: String): Int =
        if (a.length == b.length) a.compareTo(b) else a.length.compareTo(b.length)

    override fun compareTo(other: ReleaseVersion): Int {
        for (index in core.indices) {
            val cmp = compareDigits(core[index], other.core[index])
            if (cmp != 0) return cmp
        }
        if (pre.isEmpty() || other.pre.isEmpty()) {
            return when {
                pre.isEmpty() && other.pre.isEmpty() -> 0
                pre.isEmpty() -> 1
                else -> -1
            }
        }
        for (index in 0 until minOf(pre.size, other.pre.size)) {
            val a = pre[index]
            val b = other.pre[index]
            val aNum = a.all(Char::isDigit)
            val bNum = b.all(Char::isDigit)
            val cmp = when {
                aNum && bNum -> compareDigits(a, b)
                aNum -> -1
                bNum -> 1
                else -> a.compareTo(b)
            }
            if (cmp != 0) return cmp
        }
        return pre.size.compareTo(other.pre.size)
    }
}

/** Returns a safe basename for the downloaded package. */
fun safeUpdateFileName(raw: String): String {
    val cleaned = raw.substringAfterLast('/').substringAfterLast('\\')
        .replace(Regex("[^A-Za-z0-9._-]"), "_")
        .trim('.', ' ').take(128)
    if (cleaned.isBlank() || cleaned == "." || cleaned == "..") return "ffmpegpp-update.apk"
    return if (cleaned.endsWith(".apk", ignoreCase = true)) cleaned else "$cleaned.apk"
}
