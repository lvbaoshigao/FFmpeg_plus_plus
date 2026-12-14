package com.ffmpegpp.ffmpegpp_gui

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.util.Base64
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray

internal fun checkPluginImage(path: String, bytes: ByteArray, wallpaper: Boolean) {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val type = when (val ext = path.substringAfterLast('.').lowercase()) { "jpg" -> "jpeg"; else -> ext }
    val max = if (wallpaper) 16384 else 1024
    require(bounds.outWidth in 1..max && bounds.outHeight in 1..max && bounds.outMimeType == "image/$type") {
        "图片无效或过大 / Invalid or oversized image: $path"
    }
    val options = BitmapFactory.Options().apply { inSampleSize = maxOf(1, maxOf(bounds.outWidth, bounds.outHeight) / 128) }
    requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)) { "Cannot decode $path" }.recycle()
}

internal fun exportPluginSdk(context: Context, uri: Uri) {
    val assets = context.assets
    val paths = assets.open("plugin_sdk/files.json").bufferedReader().use { JSONArray(it.readText()) }
    require(paths.length() > 0)
    ZipOutputStream(requireNotNull(context.contentResolver.openOutputStream(uri, "wt")).buffered()).use { zip ->
        for (i in 0 until paths.length()) {
            val path = pluginPath(paths.getString(i))
            zip.putNextEntry(ZipEntry(path))
            assets.open("plugin_sdk/" + path.replace("/", "__")).use { it.copyTo(zip) }
            zip.closeEntry()
        }
    }
}

/** The encrypted preference is bound to one source and branch. No token is
 * embedded in a URL, catalog, graph, settings backup or plugin grant. */
internal class MarketVault(context: Context) {
    private val prefs = context.getSharedPreferences("market.secrets", Context.MODE_PRIVATE)
    private val alias = "com.ffmpegpp.market.v1"
    @Synchronized private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val current = store.getKey(alias, null) as? SecretKey
        if (current != null) return current
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }
    fun exists(source: PluginSource) = source.github != null && prefs.contains(source.hash)
    fun save(source: PluginSource, value: String) {
        if (value.isEmpty()) { check(prefs.edit().remove(source.hash).commit()); return }
        require(source.github != null && value.length <= 4096 && value.all { it.code in 33..126 }) { "Invalid GitHub token" }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(source.key.toByteArray())
        require(cipher.iv.size == 12)
        val encrypted = cipher.iv + cipher.doFinal(value.toByteArray())
        check(prefs.edit().putString(source.hash, Base64.getEncoder().encodeToString(encrypted)).commit())
    }
    fun read(source: PluginSource): String? {
        if (source.github == null) return null
        val raw = prefs.getString(source.hash, null) ?: return null
        val data = Base64.getDecoder().decode(raw)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12))
        cipher.updateAAD(source.key.toByteArray())
        return cipher.doFinal(data, 12, data.size - 12).decodeToString()
    }
}
