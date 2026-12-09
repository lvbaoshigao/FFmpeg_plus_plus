package com.ffmpegpp.ffmpegpp_gui

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.util.Locale
import java.util.concurrent.Executors

/** OPPO's permissioned TASK protocol, kept separate from standard Android Live Update requests. */
object ColorOsFluidCloud {
    private const val TAG = "ColorOsFluidCloud"
    private const val CHANNEL_ID = "ffmpegpp_task_done"
    private const val PROVIDER_AUTHORITY = "IntelligentIntent"
    private const val TEST_DURATION_SECONDS = 20
    private val executor = Executors.newSingleThreadExecutor { work ->
        Thread(work, "ffmpegpp-fluid-cloud").apply { isDaemon = true }
    }
    private val expiryHandler = Handler(Looper.getMainLooper())
    private var testExpiry: Runnable? = null
    private var testConfig: ColorOsIntegrationConfig? = null
    private var testGeneration = 0L
    @Volatile private var progressCardCreated = false
    @Volatile private var fallbackCreated = false
    @Volatile private var lastErrorCode: String? = null
    @Volatile private var lastErrorMessage: String? = null
    @Volatile private var progressDelivery = "none"

    /** Provider IPC must not block Flutter's platform/UI thread. All cloud operations share this queue. */
    fun execute(work: () -> Unit) { executor.execute(work) }

    fun colorOsVersion(): String = try {
        val method = Class.forName("android.os.SystemProperties")
            .getDeclaredMethod("get", String::class.java, String::class.java)
        arrayOf("ro.build.version.oplusrom", "ro.build.version.oplorom", "ro.build.version.opporom")
            .asSequence().map { method.invoke(null, it, "") as? String ?: "" }
            .firstOrNull { it.isNotBlank() } ?: ""
    } catch (_: Exception) { "" }

    /** This only identifies the settings audience. Provider reachability and authorization are separate. */
    fun isColorOs(): Boolean = colorOsVersion().isNotBlank() ||
        Build.MANUFACTURER.lowercase(Locale.ROOT) in setOf("oppo", "oneplus", "realme")

    fun intentShareAvailable(context: Context): Boolean = try {
        val client = context.contentResolver.acquireUnstableContentProviderClient(PROVIDER_AUTHORITY)
        val available = client != null
        client?.close()
        available
    } catch (_: Exception) { false }

    private fun integrationConfig(): ColorOsIntegrationConfig? = ColorOsIntegrationConfig.resolve(
        BuildConfig.DEBUG,
        BuildConfig.OPPO_FLUID_CLOUD_INTENT_NAME,
        BuildConfig.OPPO_FLUID_CLOUD_LAUNCHER_SERVICE_ID,
        BuildConfig.OPPO_FLUID_CLOUD_SERVICE_ID,
        BuildConfig.OPPO_FLUID_CLOUD_LEGACY_ICON_URL,
    )

    fun status(context: Context): Map<String, Any?> {
        val config = integrationConfig()
        return mapOf(
            "colorOs" to isColorOs(),
            "colorOsVersion" to colorOsVersion(),
            "intentShareAvailable" to intentShareAvailable(context),
            "integrationConfigured" to (config != null && !config.isDebugTemplate),
            "integrationAvailable" to (config != null),
            "debugBuild" to BuildConfig.DEBUG,
            "testModeAvailable" to (config?.isDebugTemplate == true),
            "usingDemoTemplate" to (config?.isDebugTemplate == true),
            "legacyIconConfigured" to (config?.legacyIconUrl != null),
            "lastErrorCode" to lastErrorCode,
            "lastErrorMessage" to lastErrorMessage,
            "progressDelivery" to progressDelivery,
        ) + LiveUpdateNotifications.status(context)
    }

    /** TASK has no generic failure milestone; preserve actual failures in an ordinary notification. */
    fun postTaskDone(context: Context, title: String, body: String, success: Boolean): Boolean {
        if (!HyperOsIsland.canPost(context)) return false
        if (success && isColorOs()) {
            val config = integrationConfig()
            if (config != null && intentShareAvailable(context) &&
                shareIntent(context, ColorOsIntentPayload.buildDoneIntent(config, title, body, true))) return true
        }
        return postPlainNotification(context, title, body)
    }

    /** Automatic tests now exercise ongoing progress rather than an unrelated completion notification. */
    fun postTestNotification(context: Context): String {
        val result = testFluidCloud(context)
        if (result["accepted"] == true) return result["delivery"] as String
        if (result["code"] == "no_permission") return "no_permission"
        return if (postPlainNotification(context, "FFmpeg++", "测试通知 · 普通通知（流体云未接收）")) {
            "notification"
        } else "unsupported"
    }

    /** Single active TASK card, with a clearly identified ordinary/Live Update fallback. */
    fun postProgress(
        context: Context,
        filename: String,
        progress: Int,
        scene: String? = null,
        title: String? = null,
        primaryText: String? = null,
        secondaryText: String? = null,
        indeterminate: Boolean = false,
        queueCount: Int = 0,
    ): Boolean {
        if (!isColorOs()) return false
        if (!HyperOsIsland.canPost(context)) {
            progressDelivery = "unavailable"
            return recordFailure("no_permission", "Notifications are disabled for this app")
        }
        val value = XiaomiIslandPresentation.fromProgress(
            filename, progress, scene, title, primaryText, secondaryText, indeterminate, queueCount,
        )
        val config = integrationConfig()
        val shared = if (config != null && intentShareAvailable(context)) {
            shareIntent(context, ColorOsIntentPayload.buildProgressIntent(
                config, filename, progress, if (progressCardCreated) 1 else 0, value,
            ))
        } else {
            recordFailure(
                if (config == null) "integration_unconfigured" else "provider_unavailable",
                if (config == null) "OPPO-issued production identifiers are not configured"
                    else "IntelligentIntent provider is unavailable",
            )
        }
        if (shared) {
            progressCardCreated = true
            progressDelivery = "fluidcloud"
            if (fallbackCreated && HyperOsIsland.endProgress(context)) fallbackCreated = false
            return true
        }
        val notified = HyperOsIsland.postProgress(
            context, filename, progress, scene, title, primaryText, secondaryText, indeterminate, queueCount,
        )
        fallbackCreated = fallbackCreated || notified
        progressDelivery = when {
            !notified -> "unavailable"
            (value.scene == XiaomiIslandScene.PROCESSING || value.scene == XiaomiIslandScene.FINALIZING) &&
                LiveUpdateNotifications.isSupported() && LiveUpdateNotifications.promotedNotificationsAllowed(context) &&
                LiveUpdateNotifications.progressChannelPromotable(context) -> "live_update"
            else -> "notification"
        }
        return notified
    }

    /** Failed destruction retains the identity so a subsequent cleanup can retry. */
    fun endProgress(context: Context): Boolean {
        val fallbackEnded = !fallbackCreated || HyperOsIsland.endProgress(context)
        if (fallbackEnded) fallbackCreated = false
        val config = integrationConfig()
        val cloudEnded = !progressCardCreated || (config != null &&
            shareIntent(context, ColorOsIntentPayload.buildProgressEndIntent(config)))
        if (cloudEnded) progressCardCreated = false
        if (cloudEnded && fallbackEnded) progressDelivery = "none"
        return cloudEnded && fallbackEnded
    }

    /** Separate entity/id, real provider response, no silent ordinary-notification substitution. */
    fun testFluidCloud(context: Context): Map<String, Any?> {
        if (!isColorOs()) return testFailure("unsupported_device", "This device is not identified as an OPlus ROM")
        if (!HyperOsIsland.canPost(context)) return testFailure("no_permission", "Allow app notifications before testing")
        HyperOsIsland.ensureChannels(context)
        if (!stopFluidCloudTest(context)) return testResult(false, "unavailable")
        val config = integrationConfig()
        if (config != null && intentShareAvailable(context)) {
            val sample = XiaomiIslandPresentation.fromProgress(
                "示例视频.mp4", 42, scene = "processing", primaryText = "42%",
                secondaryText = "2.1x · 剩余 00:48 · 等待 2 项",
            )
            val accepted = shareIntent(context, ColorOsIntentPayload.buildProgressIntent(
                config, sample.filename, 42, 0, sample, ColorOsIntentPayload.TEST_ENTITY_ID,
            ))
            if (!accepted) return testResult(false, "unavailable")
            testConfig = config
            val app = context.applicationContext
            val generation = ++testGeneration
            val expiry = Runnable { execute {
                // An expiry already enqueued before a restart must not stop the newer test.
                if (testGeneration == generation) stopFluidCloudTest(app)
            } }
            testExpiry = expiry
            expiryHandler.postDelayed(expiry, TEST_DURATION_SECONDS * 1000L)
            return testResult(true, "fluidcloud")
        }
        recordFailure(
            if (config == null) "integration_unconfigured" else "provider_unavailable",
            if (config == null) "OPPO-issued production identifiers are not configured"
                else "IntelligentIntent provider is unavailable",
        )
        // This is a standard promoted ongoing request, not private OPPO authorization.
        if (!LiveUpdateNotifications.isSupported()) return testResult(false, "unavailable")
        if (!LiveUpdateNotifications.promotedNotificationsAllowed(context)) {
            return testFailure("promotion_disabled", "Allow Live Updates in the system notification settings")
        }
        if (!LiveUpdateNotifications.progressChannelEnabled(context)) {
            return testFailure("progress_channel_blocked", "The transcoding progress notification channel is disabled")
        }
        if (!LiveUpdateNotifications.progressChannelPromotable(context)) {
            return testFailure("progress_channel_minimized", "The progress channel importance is too low for Live Updates")
        }
        val accepted = LiveUpdateNotifications.postTest(context)
        if (!accepted) return testFailure("live_update_rejected", "The system rejected the Live Update sample")
        return testResult(true, "live_update")
    }

    fun stopFluidCloudTest(context: Context): Boolean {
        testGeneration++
        testExpiry?.let { expiryHandler.removeCallbacks(it) }
        testExpiry = null
        val fallbackEnded = LiveUpdateNotifications.stopTest(context)
        val config = testConfig
        val cloudEnded = config == null || shareIntent(
            context, ColorOsIntentPayload.buildProgressEndIntent(config, ColorOsIntentPayload.TEST_ENTITY_ID),
        )
        if (cloudEnded) testConfig = null
        return fallbackEnded && cloudEnded
    }

    private fun testFailure(code: String, message: String): Map<String, Any?> {
        recordFailure(code, message)
        return testResult(false, "unavailable")
    }

    private fun testResult(accepted: Boolean, delivery: String): Map<String, Any?> = mapOf(
        "accepted" to accepted,
        "delivery" to delivery,
        "code" to lastErrorCode,
        "message" to lastErrorMessage,
        "usingDemoTemplate" to (integrationConfig()?.isDebugTemplate == true),
        "durationSeconds" to TEST_DURATION_SECONDS,
    )

    private fun shareIntent(context: Context, intentData: String): Boolean {
        val client = try {
            context.contentResolver.acquireUnstableContentProviderClient(PROVIDER_AUTHORITY)
        } catch (e: Exception) {
            return recordFailure("provider_exception", e.message ?: "Could not acquire IntelligentIntent provider")
        } ?: return recordFailure("provider_unavailable", "IntelligentIntent provider is unavailable")
        return try {
            val result = client.call("shareIntent", null, Bundle().apply { putString("intentData", intentData) })
            val parsed = ColorOsIntentPayload.parseShareResult(result?.getString("result"))
            if (parsed.success) {
                lastErrorCode = null
                lastErrorMessage = null
                true
            } else {
                recordFailure(parsed.code ?: "provider_error", parsed.message ?: "Provider rejected the intent")
            }
        } catch (e: Exception) {
            recordFailure("provider_exception", e.message ?: "IntelligentIntent provider call failed")
        } finally {
            try { client.close() } catch (_: Exception) {}
        }
    }

    private fun recordFailure(code: String, message: String): Boolean {
        lastErrorCode = code.take(80)
        lastErrorMessage = message.take(256)
        android.util.Log.w(TAG, "Fluid Cloud: " + lastErrorCode + " " + lastErrorMessage)
        return false
    }

    private fun postPlainNotification(context: Context, title: String, body: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !HyperOsIsland.canPost(context)) return false
        return try {
            HyperOsIsland.ensureChannels(context)
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE) return false
            val icon = context.resources.getIdentifier("ic_notification", "drawable", context.packageName)
                .takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            val content = launch?.let {
                it.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            }
            val notification = Notification.Builder(context, CHANNEL_ID)
                .setContentTitle(title).setContentText(body).setSmallIcon(icon)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true).setContentIntent(content).build()
            manager.notify(CHANNEL_ID, 0, notification)
            true
        } catch (_: Exception) { false }
    }
}
