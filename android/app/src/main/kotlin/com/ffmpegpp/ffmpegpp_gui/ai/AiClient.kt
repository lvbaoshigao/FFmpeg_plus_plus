package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.*
import org.json.JSONObject
import java.io.BufferedReader
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

private class AiBoundedStream(input: InputStream, private var remaining: Int) : FilterInputStream(input) {
    override fun read(): Int = super.read().also { if (it >= 0 && --remaining < 0) throw IOException("Response limit") }
    override fun read(b: ByteArray, off: Int, len: Int): Int = super.read(b, off, minOf(len, remaining + 1)).also {
        if (it > 0) { remaining -= it; if (remaining < 0) throw IOException("Response limit") }
    }
}

internal class AiFailure(message: String) : IOException(message)
internal class AiClient(private val profile: AiProfile, private val auth: AiCredentials,
    private val rotation: Int, private val zh: Boolean) {
    private fun t(cn: String, en: String) = aiText(zh, cn, en)
    private fun failure(code: Int) = AiFailure("HTTP $code · " + when (code) {
        401, 403 -> t("请检查 API 密钥、请求头和账户权限", "Check your API key, headers and permissions")
        404 -> t("请检查端点路径和模型 ID", "Check your endpoint path and model ID")
        429 -> t("已达请求或配额上限，请稍后重试", "Rate or quota limit reached. Try later")
        in 300..399 -> t("不跟随重定向，请填写最终地址", "Use the final endpoint URL. Redirects are disabled")
        in 500..599 -> t("服务暂不可用，请稍后重试", "Service unavailable. Try again later")
        else -> t("请检查模型、协议和生成参数", "Check the model, protocol and generation parameters")
    })

    suspend fun discover() = request(null) { reader -> aiModelIds(reader.readText()) }
    suspend fun balance(): String {
        val root = profile.discovery().substringBefore('?').removeSuffix("/models")
        for (path in listOf("/dashboard/billing/credit_grants", "/user/info")) {
            val row = try { request(null, root + path) { JSONObject(it.readText()) } }
                catch (_: AiFailure) { continue }
            val quota = row.optJSONObject("data")
            val remaining = row.optDouble("total_available").takeIf { it.isFinite() }
                ?: quota?.optDouble("quota")?.takeIf { it.isFinite() }?.div(500000.0)
            val used = row.optDouble("total_used").takeIf { it.isFinite() }
                ?: quota?.optDouble("used_quota")?.takeIf { it.isFinite() }?.div(500000.0)
            val total = row.optDouble("total_granted").takeIf { it.isFinite() }
            val labels = listOfNotNull(remaining?.let { t("可用", "Available") + " $%.2f".format(it) },
                used?.let { t("已用", "Used") + " $%.2f".format(it) }, total?.let { t("总计", "Total") + " $%.2f".format(it) })
            if (labels.isNotEmpty()) return labels.joinToString(" · ")
        }
        throw AiFailure(t("无法查询余额，服务可能不支持此接口", "Balance unavailable. The provider may not support billing queries"))
    }
    suspend fun complete(model: AiModel, prompt: String, turns: List<AiTurn>, actions: List<String> = emptyList(),
        limit: Int = model.maxTokens ?: profile.maxTokens, delta: (String, String) -> Unit = { _, _ -> }): AiReply {
        val body = withContext(Dispatchers.Default) { aiPayload(profile, model, prompt, turns, actions, limit) }
        return request(body) { reader -> AiDecoder(profile.protocol, delta).decode(reader) }
    }

    private suspend fun <T> request(body: JSONObject?, endpoint: String? = null, decode: (BufferedReader) -> T): T {
        profile.check(zh, requireModel = body != null)
        val headers = auth.requestHeaders(profile, rotation, zh)
        return suspendCancellableCoroutine { continuation ->
            val current = AtomicReference<HttpURLConnection>()
            val io = CoroutineScope(Dispatchers.IO)
            val job = io.launch {
                try {
                    val proxy = profile.proxy.takeIf { it.isNotEmpty() }?.let {
                        val uri = URI(it)
                        val port = uri.port.takeIf { n -> n > 0 } ?: if (uri.scheme == "https") 443 else 80
                        Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved(uri.host, port))
                    }
                    val url = URI(endpoint ?: if (body == null) profile.discovery() else profile.endpoint).toURL()
                    repeat(6) { attempt ->
                        ensureActive()
                        val connection = (if (proxy == null) url.openConnection() else url.openConnection(proxy)) as HttpURLConnection
                        current.set(connection)
                        try {
                            ensureActive()
                            connection.apply {
                                instanceFollowRedirects = false
                                useCaches = false
                                connectTimeout = if (body == null) 10000 else 20000
                                readTimeout = if (body == null) 10000 else 90000
                                setRequestProperty("Accept", if (body?.optBoolean("stream") == true) "text/event-stream, application/json" else "application/json")
                                if (body != null) {
                                    requestMethod = "POST"
                                    doOutput = true
                                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                                }
                                headers.forEach { (key, value) -> setRequestProperty(key, value) }
                            }
                            if (body != null) {
                                val bytes = body.toString().encodeToByteArray()
                                if (bytes.size > 36 * 1024 * 1024) throw AiFailure(t("请求过大，请移除部分附件", "Request too large. Remove some attachments"))
                                connection.setFixedLengthStreamingMode(bytes.size)
                                connection.outputStream.use { it.write(bytes) }
                            }
                            val code = connection.responseCode
                            if (code !in 200..299) {
                                if (body != null && code in listOf(400, 422) && attempt < 5) {
                                    val detail = connection.errorStream?.bufferedReader()?.use { reader ->
                                        val buf = CharArray(8192)
                                        String(buf, 0, reader.read(buf).coerceAtLeast(0))
                                    }.orEmpty()
                                    if (adjustAiRequest(body, detail)) return@repeat
                                }
                                throw failure(code)
                            }
                            val limit = (if (body == null) 2 else 12) * 1024 * 1024
                            val result = AiBoundedStream(connection.inputStream, limit).bufferedReader().use(decode)
                            continuation.resume(result)
                            return@launch
                        } finally {
                            current.compareAndSet(connection, null)
                            connection.disconnect()
                        }
                    }
                } catch (e: Exception) {
                    if (continuation.isActive) continuation.resumeWithException(when (e) {
                        is AiFailure -> e
                        is SocketTimeoutException -> AiFailure(t("响应超时，请检查网络或稍后重试", "Response timed out. Check your network or retry"))
                        is javax.net.ssl.SSLException -> AiFailure(t("TLS 验证失败，请核对地址和证书", "TLS verification failed. Check endpoint and certificate"))
                        else -> AiFailure(t("连接或响应异常，请检查网络、协议和端点", "Connection or response failed. Check network, API protocol and endpoint"))
                    })
                }
            }
            continuation.invokeOnCancellation {
                job.cancel()
                current.getAndSet(null)?.let { connection -> io.launch { connection.disconnect() } }
            }
        }
    }
}
