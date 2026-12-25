package com.ffmpegpp.ffmpegpp_gui

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.luminance
import androidx.compose.material3.MaterialTheme
import androidx.core.content.IntentCompat
import androidx.core.view.WindowCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    private val app get() = (application as MobileApplication).app

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            MobileTheme(app) {
                val light = MaterialTheme.colorScheme.background.luminance() > .5f
                val highRate = app.settings.optBoolean("highRefreshRate", true)
                LaunchedEffect(light, highRate) {
                    WindowCompat.getInsetsController(window, window.decorView).apply {
                        isAppearanceLightStatusBars = light
                        isAppearanceLightNavigationBars = light
                    }
                    @Suppress("DEPRECATION")
                    val display = if (Build.VERSION.SDK_INT >= 30) display else windowManager.defaultDisplay
                    val mode = display?.mode
                    val preferred = if (highRate && mode != null) display.supportedModes
                        .filter { it.physicalHeight == mode.physicalHeight && it.physicalWidth == mode.physicalWidth }
                        .maxOfOrNull { it.refreshRate } else null
                    window.attributes = window.attributes.apply { preferredRefreshRate = preferred ?: 0f }
                }
                Workspace(app)
            }
        }
        if (savedInstanceState == null) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        if (intent.action == "com.ffmpegpp.ffmpegpp_gui.OPEN_QUEUE") {
            app.runJob {
                snapshotFlow { app.loaded }.first { it }
                app.go(if (mobileNavVisible(app.settings, "queue")) "queue" else "project")
            }
            return
        }
        val uris = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE -> IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            else -> emptyList()
        }.distinct().filter { it.scheme == "content" && it.authority?.substringAfterLast('@') != "$packageName.fileprovider" }
        if (uris.isEmpty()) return
        app.runJob {
            snapshotFlow { app.loaded }.first { it }
            val (configs, media) = withContext(Dispatchers.IO) {
                uris.partition { uri ->
                    val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null }
                    name.orEmpty().substringAfterLast('.').lowercase() in setOf("json", "fppx", "fppx2", "fppx3")
                }
            }
            if (media.isNotEmpty()) {
                app.go("project")
                importMedia(app, media)
            }
            if (configs.isNotEmpty()) {
                app.go("library")
                configs.forEach { app.library.importConfig(it) }
            }
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (event.repeatCount == 0 && app.loaded) {
            val key = KeyEvent.keyCodeToString(keyCode).removePrefix("KEYCODE_")
            val held = buildSet {
                if (event.isCtrlPressed) add("CONTROL")
                if (event.isShiftPressed) add("SHIFT")
                if (event.isAltPressed) add("ALT")
                if (event.isMetaPressed) add("META")
                add(key)
            }
            val bindings = app.settings.optJSONObject("keyBindings")
            fun matches(id: String): Boolean {
                val custom = bindings?.optJSONArray(id)
                val keys = if (custom == null) shortcutSpecs.first { it.id == id }.default
                    else List(custom.length()) { custom.optString(it) }
                return keys.map(::normalizedKey).toSet() == held
            }
            when {
                matches("nav_projects") -> app.go("project")
                matches("nav_queue") -> app.go("queue")
                matches("nav_settings") -> app.go("settings")
                matches("queue_add_all") -> app.queue.enqueue(app.media.toList())
                matches("queue_start_all") -> app.queue.start()
                matches("queue_stop_all") -> app.queue.cancelAll()
                app.route == "project" && matches("project_select_all") -> projectShortcut("select_all")
                app.route == "project" && matches("project_search") -> projectShortcut("search")
                app.route == "project" && matches("project_add") -> projectShortcut("add")
                app.route == "project" && matches("project_clear_all") -> projectShortcut("clear")
                else -> return super.onKeyDown(keyCode, event)
            }
            return true
        }
        return super.onKeyDown(keyCode, event)
    }
}
