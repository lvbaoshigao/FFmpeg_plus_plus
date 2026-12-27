package com.ffmpegpp.ffmpegpp_gui

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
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
                    val name = contentResolver.importDisplayName(uri)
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
        if (!app.loaded || currentFocus?.onCheckIsTextEditor() == true) return super.onKeyDown(keyCode, event)
        val held = shortcutKeys(event)?.map(::normalizedKey)?.toSet() ?: return super.onKeyDown(keyCode, event)
        val action = shortcutAction(app.route, app.settings.optJSONObject("keyBindings"), held)
            ?: return super.onKeyDown(keyCode, event)
        when (action.id) {
            "nav_projects" -> app.go("project")
            "nav_queue" -> app.go("queue")
            "nav_library" -> app.go("library")
            "nav_settings" -> app.go("settings")
            // The focused canvas handles its own actions, and only while its panels are closed.
            else -> if (action.context == ShortcutContext.Canvas) return super.onKeyDown(keyCode, event)
                else app.pageShortcuts.tryEmit(action)
        }
        return true
    }
}
