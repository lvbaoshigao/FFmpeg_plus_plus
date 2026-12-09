package com.ffmpegpp.ffmpegpp_gui

import android.app.Notification
import android.app.NotificationManager
import android.app.NotificationChannel
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings

/** Android Live Update requests. Eligibility and user permission never guarantee OEM promotion. */
object LiveUpdateNotifications {
    const val PROGRESS_CHANNEL_ID = "ffmpegpp_island_progress"
    private const val TEST_CHANNEL_ID = "ffmpegpp_live_update_test"
    private const val TEST_TAG = "ffmpegpp_live_update_test"
    private const val TEST_ID = 42
    private const val TEST_TIMEOUT_MS = 20_000L
    private const val REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"
    private const val PROMOTION_SETTINGS_ACTION = "android.settings.APP_NOTIFICATION_PROMOTION_SETTINGS"

    fun isSupported(): Boolean = Build.VERSION.SDK_INT >= 36

    /** Separate from POST_NOTIFICATIONS: users may allow ordinary notifications but deny promotion. */
    fun promotedNotificationsAllowed(context: Context): Boolean {
        if (!isSupported()) return false
        return try {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            NotificationManager::class.java.getMethod("canPostPromotedNotifications")
                .invoke(manager) as? Boolean ?: false
        } catch (_: Exception) {
            false
        }
    }

    /** null means absent/unreadable; IMPORTANCE_NONE means explicitly disabled. */
    fun channelImportance(context: Context, channelId: String): Int? = try {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) null
        else {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.getNotificationChannel(channelId)?.importance
        }
    } catch (_: Exception) {
        null
    }

    fun progressChannelEnabled(context: Context): Boolean =
        channelImportance(context, PROGRESS_CHANNEL_ID)?.let {
            it != NotificationManager.IMPORTANCE_NONE
        } ?: false

    /** A minimized channel may still show ordinary notifications but cannot promote them. */
    fun progressChannelPromotable(context: Context): Boolean =
        channelImportance(context, PROGRESS_CHANNEL_ID)?.let {
            it >= NotificationManager.IMPORTANCE_LOW
        } ?: false

    fun status(context: Context): Map<String, Any?> = mapOf(
        "liveUpdatesSupported" to isSupported(),
        "promotedNotificationsAllowed" to promotedNotificationsAllowed(context),
        "progressChannelEnabled" to progressChannelEnabled(context),
        "progressChannelPromotable" to progressChannelPromotable(context),
        "progressChannelImportance" to channelImportance(context, PROGRESS_CHANNEL_ID),
    )

    /** Standard style is eligible; ProgressStyle is optional for promotion. */
    fun requestPromotion(builder: Notification.Builder, shortCriticalText: String) {
        if (!isSupported()) return
        try {
            Notification.Builder::class.java
                .getMethod("setRequestPromotedOngoing", Boolean::class.javaPrimitiveType)
                .invoke(builder, true)
        } catch (_: Exception) {
            // EXTRA_REQUEST_PROMOTED_ONGOING is the documented equivalent request.
            builder.extras.putBoolean(REQUEST_PROMOTED_ONGOING, true)
        }
        try {
            Notification.Builder::class.java
                .getMethod("setShortCriticalText", String::class.java)
                .invoke(builder, shortCriticalText)
        } catch (_: Exception) {}
    }

    /**
     * A distinct 20-second sample, never a task update or Xiaomi focus notification.
     * true means notify() accepted the request, not that the system promoted it.
     */
    fun postTest(context: Context): Boolean {
        if (!isSupported() || !HyperOsIsland.canPost(context)) return false
        HyperOsIsland.ensureChannels(context)
        if (!progressChannelPromotable(context)) return false
        return try {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(TEST_CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(TEST_CHANNEL_ID, "实时更新测试", NotificationManager.IMPORTANCE_LOW)
                        .apply {
                            description = "独立的 20 秒 Live Update 测试，不影响任务进度"
                            setShowBadge(false)
                        },
                )
            }
            val testImportance = channelImportance(context, TEST_CHANNEL_ID) ?: return false
            if (testImportance < NotificationManager.IMPORTANCE_LOW) return false
            val icon = context.resources.getIdentifier("ic_notification", "drawable", context.packageName)
                .takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info
            val body = "示例视频.mp4 · 42% · 1.8× · 剩余 00:24"
            val builder = Notification.Builder(context, TEST_CHANNEL_ID)
                .setContentTitle("FFmpeg++ · 实时更新测试")
                .setContentText(body)
                .setSmallIcon(icon)
                .setProgress(100, 42, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setTimeoutAfter(TEST_TIMEOUT_MS)
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            if (launch != null) {
                launch.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                builder.setContentIntent(PendingIntent.getActivity(
                    context, TEST_ID, launch,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ))
            }
            requestPromotion(builder, "42%")
            manager.notify(TEST_TAG, TEST_ID, builder.build())
            true
        } catch (_: Exception) {
            false
        }
    }

    fun stopTest(context: Context): Boolean = try {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(TEST_TAG, TEST_ID)
        true
    } catch (_: Exception) {
        false
    }

    /** OEMs may omit the dedicated screen, so fall back to ordinary app notification settings. */
    fun openPromotionSettings(context: Context): Boolean {
        if (isSupported()) {
            try {
                context.startActivity(Intent(PROMOTION_SETTINGS_ACTION).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                })
                return true
            } catch (_: Exception) {}
        }
        return HyperOsIsland.openNotificationSettings(context)
    }
}
