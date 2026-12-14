package com.ffmpegpp.ffmpegpp_gui

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Bind a box to one profile and endpoint. Moving it to another gateway must fail authentication. */
internal object AiVault {
    private const val alias = "ffmpegpp.ai.mobile.v1"
    @Synchronized
    private fun secret(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
    }

    private fun aad(p: AiProfile) = JSONArray(listOf(alias, p.id, p.base.substringBefore('?'),
        p.path.substringBefore('?'), p.protocol.name, p.proxy)).toString().encodeToByteArray()

    fun seal(p: AiProfile, auth: AiCredentials, key: () -> SecretKey = { secret(true) }): AiProfile {
        val clean = p.copy(base = p.base.substringBefore('?'), path = p.path.substringBefore('?'), vault = "")
        if (clean.base == p.base && clean.path == p.path && auth.key.isBlank() && auth.keys.isEmpty() && auth.headers.isBlank()) return clean
        val plaintext = JSONObject().put("key", auth.key).put("keys", JSONArray(auth.keys)).put("headers", auth.headers)
            .put("baseQuery", p.base.removePrefix(clean.base)).put("pathQuery", p.path.removePrefix(clean.path)).toString().encodeToByteArray()
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key())
            cipher.updateAAD(aad(clean))
            check(cipher.iv.size == 12)
            return clean.copy(vault = Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(plaintext)))
        } finally { plaintext.fill(0) }
    }

    fun open(p: AiProfile, key: () -> SecretKey = { secret(false) }): Pair<AiProfile, AiCredentials> {
        if (p.vault.isEmpty()) return p to AiCredentials()
        val bytes = Base64.getDecoder().decode(p.vault)
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD(aad(p))
        val plaintext = cipher.doFinal(bytes, 12, bytes.size - 12)
        val row = try { JSONObject(plaintext.decodeToString()) } finally { plaintext.fill(0) }
        return p.copy(base = p.base + row.getString("baseQuery"), path = p.path + row.getString("pathQuery")) to
            AiCredentials(row.getString("key"), row.getJSONArray("keys").aiStrings(), row.getString("headers"))
    }
}
