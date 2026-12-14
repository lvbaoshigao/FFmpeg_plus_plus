package com.ffmpegpp.ffmpegpp_gui

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.zip.CRC32
import java.util.zip.Inflater

internal const val pluginPackageLimit = 16 shl 20
internal const val pluginFileLimit = 8 shl 20
internal const val pluginJsonLimit = 256 shl 10
internal const val pluginIoLimit = 128 shl 10

internal fun ByteArray.pluginDigest(): String = MessageDigest.getInstance("SHA-256")
    .digest(this).joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }

internal fun InputStream.pluginBytes(max: Int, progress: (Int) -> Unit = {}): ByteArray {
    val out = ByteArrayOutputStream(minOf(max, 64 * 1024))
    val buffer = ByteArray(32768)
    while (true) {
        val read = read(buffer)
        if (read < 0) return out.toByteArray()
        require(read <= max - out.size()) { "文件超过大小限制 / Size limit exceeded ($max)" }
        out.write(buffer, 0, read)
        progress(out.size())
    }
}

private val fileNamePattern = Regex("[a-zA-Z0-9_./-]{1,240}")
private val reservedDevice = Regex("con|prn|aux|nul|com[1-9]|lpt[1-9]", RegexOption.IGNORE_CASE)
internal fun pluginPath(name: String): String {
    require(fileNamePattern.matches(name) && name.split('/').all {
        it.isNotEmpty() && !it.endsWith('.') && !reservedDevice.matches(it.substringBefore('.'))
    }) { "插件路径无效 / Unsafe package path" }
    return name
}

/** Validate both directories before allocating or writing anything from the archive.
 * Only regular stored/deflated files enter the staging directory. Never unpack links. */
internal fun readPluginZip(bytes: ByteArray): Map<String, ByteArray> {
    require(bytes.size in 22..pluginPackageLimit) { "Invalid .fppplugin size" }
    val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
    fun word(at: Int) = data.getShort(at).toInt() and 65535
    fun int(at: Int) = data.getInt(at)
    fun valid(ok: Boolean) = require(ok) { "插件 ZIP 无效或超出限制 / Invalid or oversized plugin ZIP" }
    val end = (bytes.size - 22 downTo maxOf(0, bytes.size - 65557)).firstOrNull {
        int(it) == 0x06054b50 && it + 22 + word(it + 20) == bytes.size
    } ?: error("请选择 .fppplugin 安装包 / Expected .fppplugin ZIP")
    val count = word(end + 10)
    val central = int(end + 16)
    valid(int(end + 4) == 0 && count in 1..256 && word(end + 8) == count &&
        central in 0..end && int(end + 12) == end - central)
    data class Entry(val name: String, val directory: Boolean, val method: Int, val offset: Int,
                     val start: Int, val compressed: Int, val size: Int, val crc: Int)
    val names = mutableMapOf<String, Boolean>()
    val entries = mutableListOf<Entry>()
    var cursor = central
    var total = 0
    repeat(count) {
        valid(cursor + 46 <= end && int(cursor) == 0x02014b50)
        val flags = word(cursor + 8)
        val method = word(cursor + 10)
        val crc = int(cursor + 16)
        val compressed = int(cursor + 20)
        val size = int(cursor + 24)
        val len = word(cursor + 28)
        val attributes = int(cursor + 38)
        val offset = int(cursor + 42)
        val next = cursor + 46 + len + word(cursor + 30) + word(cursor + 32)
        valid(next <= end && len in 1..241 && word(cursor + 34) == 0 && flags and 0x080e.inv() == 0 &&
            (method == 0 || method == 8) && compressed in 0..pluginPackageLimit && size in 0..pluginFileLimit &&
            offset in 0..central - 30)
        val raw = String(bytes, cursor + 46, len, Charsets.US_ASCII)
        val directory = raw.endsWith('/')
        val path = pluginPath(raw.removeSuffix("/"))
        val mode = attributes ushr 16 and 0xf000
        valid((mode == 0 || mode == if (directory) 0x4000 else 0x8000) &&
            (directory || attributes and 16 == 0) && (!directory || size == 0) &&
            names.put(path.lowercase(), directory) == null)
        total += size
        valid(total <= 32 shl 20 && (path != "manifest.json" || size <= pluginJsonLimit))
        val payload = offset + 30 + len + word(offset + 28)
        valid(int(offset) == 0x04034b50 && word(offset + 6) == flags && word(offset + 8) == method &&
            word(offset + 26) == len && payload + compressed <= central &&
            (0 until len).all { bytes[cursor + 46 + it] == bytes[offset + 30 + it] })
        if (flags and 8 == 0) valid(int(offset + 14) == crc && int(offset + 18) == compressed && int(offset + 22) == size)
        entries += Entry(path, directory, method, offset, payload, compressed, size, crc)
        cursor = next
    }
    valid(cursor == end && entries.any { it.name == "manifest.json" && !it.directory })
    var previousEnd = 0
    val files = linkedMapOf<String, ByteArray>()
    for (e in entries.sortedBy { it.offset }) {
        valid(e.offset >= previousEnd)
        previousEnd = e.start + e.compressed
        val key = e.name.lowercase()
        for (i in key.indices) if (key[i] == '/') valid(names[key.substring(0, i)] != false)
        val result = if (e.method == 0) {
            valid(e.size == e.compressed)
            bytes.copyOfRange(e.start, previousEnd)
        } else {
            val inflater = Inflater(true)
            try {
                inflater.setInput(bytes, e.start, e.compressed)
                val out = ByteArray(e.size)
                var produced = 0
                while (produced < e.size) {
                    val countRead = inflater.inflate(out, produced, e.size - produced)
                    valid(countRead > 0)
                    produced += countRead
                }
                valid(inflater.inflate(ByteArray(1)) == 0 && inflater.finished() && inflater.remaining == 0)
                out
            } finally { inflater.end() }
        }
        valid(CRC32().apply { update(result) }.value.toInt() == e.crc)
        if (!e.directory) files[e.name] = result
    }
    return files
}

internal class PluginVersion(text: String) : Comparable<PluginVersion> {
    private val base: List<String>
    private val pre: List<String>
    init {
        require(text.length in 1..256 && format.matches(text)) { "无效版本号 / Invalid SemVer: $text" }
        val plain = text.substringBefore('+')
        base = plain.substringBefore('-').split('.')
        pre = if ('-' in plain) plain.substringAfter('-').split('.') else emptyList()
        require(pre.none { it.length > 1 && it.startsWith('0') && it.all(Char::isDigit) })
    }
    override fun compareTo(other: PluginVersion): Int {
        fun compare(left: List<String>, right: List<String>): Int {
            for (index in 0 until minOf(left.size, right.size)) {
                val a = left[index]
                val b = right[index]
                if (a == b) continue
                val na = a.all(Char::isDigit)
                val nb = b.all(Char::isDigit)
                if (na != nb) return if (na) -1 else 1
                if (na && a.length != b.length) return a.length.compareTo(b.length)
                return a.compareTo(b)
            }
            return left.size.compareTo(right.size)
        }
        val number = compare(base, other.base)
        if (number != 0) return number
        if (pre.isEmpty() != other.pre.isEmpty()) return if (pre.isEmpty()) 1 else -1
        return compare(pre, other.pre)
    }
    fun matches(range: String): Boolean {
        require(range.isNotBlank() && range.length <= 1024)
        if (range.trim() == "*") return true
        val terms = range.trim().split(Regex("\\s+"))
        require(terms.size <= 16)
        return terms.map { term ->
            val sign = term.takeWhile { it in ">=<" }
            val delta = compareTo(PluginVersion(term.drop(sign.length)))
            when (sign) {
                ">=" -> delta >= 0
                "<=" -> delta <= 0
                ">" -> delta > 0
                "<" -> delta < 0
                "=", "" -> delta == 0
                else -> error("Invalid version range: $range")
            }
        }.all { it }
    }
    private companion object {
        val format = Regex("(0|[1-9][0-9]*)([.](0|[1-9][0-9]*)){2}(-[0-9A-Za-z-]+([.][0-9A-Za-z-]+)*)?([+][0-9A-Za-z-]+([.][0-9A-Za-z-]+)*)?")
    }
}
