package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.app.Notification
import android.graphics.drawable.Icon
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class HyperOsNotificationTest {
    @Test fun serviceAndPreviewRegisterAllImageKeysAndKeepTheNativeFallback() {
        val context = RuntimeEnvironment.getApplication()
        val sample = XiaomiIslandPresentation.fromProgress("/private/movie.mp4", 42)
        for (preview in listOf(false, true)) {
            val builder = Notification.Builder(context, LiveUpdateNotifications.PROGRESS_CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_dialog_info).setProgress(100, 42, false)
            assertTrue(HyperOsIsland.attachIsland(context, builder, sample, preview = preview))
            val notification = builder.build()
            assertEquals(42, notification.extras.getInt(Notification.EXTRA_PROGRESS))
            assertEquals(android.R.drawable.ic_dialog_info, notification.smallIcon.resId)
            val extras = notification.extras
            val data = JSONObject(extras.getString("miui.focus.param")!!).getJSONObject("param_v2")
            val pictures = extras.getBundle("miui.focus.pics")!!
            val key = data.getJSONObject("picInfo").getString("pic")
            assertNotNull(pictures.getParcelable(key, Icon::class.java))
            assertEquals(key, data.getString("aodPic"))
            assertFalse(data.getBoolean("islandFirstFloat"))
            assertEquals(if (preview) 20 else 3600, data.getJSONObject("param_island").getInt("islandTimeout"))
            assertEquals("movie.mp4", data.getJSONObject("baseInfo").getString("content"))
        }
    }

    @Test fun oversizedIslandDoesNotDamageTheStandardNotification() {
        val context = RuntimeEnvironment.getApplication()
        val builder = Notification.Builder(context, LiveUpdateNotifications.PROGRESS_CHANNEL_ID)
            .setContentTitle("fallback").setSmallIcon(android.R.drawable.ic_dialog_info)
        val huge = XiaomiIslandPresentation.fromProgress("movie", 82).copy(title = "测".repeat(1200))
        assertFalse(HyperOsIsland.attachIsland(context, builder, huge))
        val extras = builder.build().extras
        assertFalse(extras.containsKey("miui.focus.param"))
        assertFalse(extras.containsKey("miui.focus.pics"))
        assertEquals("fallback", extras.getCharSequence(Notification.EXTRA_TITLE))
    }
}
