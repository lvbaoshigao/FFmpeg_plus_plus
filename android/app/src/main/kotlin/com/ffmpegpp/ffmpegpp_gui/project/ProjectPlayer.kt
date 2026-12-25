package com.ffmpegpp.ffmpegpp_gui

import android.graphics.SurfaceTexture
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.view.Surface
import android.view.TextureView
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File

/** Owns one player and one surface, only for the visible preview. All callbacks run on Main. */
private class ProjectPlayer(private val app: MobileApp, private val item: MediaItem) : TextureView.SurfaceTextureListener {
    private val audio = app.context.getSystemService(AudioManager::class.java)
    private val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(attributes)
        .setOnAudioFocusChangeListener { if (it < 0) pause() }.build()
    private var player: MediaPlayer? = null
    private var surface: Surface? = null
    var playing by mutableStateOf(false)
        private set
    var prepared by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var position by mutableIntStateOf(0)
        private set
    var duration by mutableIntStateOf(0)
        private set
    var ratio by mutableFloatStateOf(16f / 9f)
        private set

    fun prepare(start: Int) {
        try {
            val instance = MediaPlayer()
            player = instance
            instance.setAudioAttributes(attributes)
            instance.setOnVideoSizeChangedListener { _, width, height ->
                if (width > 0 && height > 0) ratio = width.toFloat() / height
            }
            instance.setOnPreparedListener {
                if (it !== player) return@setOnPreparedListener
                prepared = true
                duration = it.duration.coerceAtLeast(0)
                if (start > 0 || item.kind == "video") seek(start)
            }
            instance.setOnCompletionListener {
                if (it !== player) return@setOnCompletionListener
                playing = false
                position = duration
                audio?.abandonAudioFocusRequest(focus)
            }
            instance.setOnErrorListener { source, what, extra ->
                if (source === player) fail("MediaPlayer $what / $extra")
                true
            }
            instance.setDataSource(item.path)
            surface?.let(instance::setSurface)
            instance.prepareAsync()
        } catch (e: Exception) {
            fail(e.message.orEmpty())
        }
    }

    private fun fail(reason: String) {
        failed = true
        app.log("${item.name}: $reason", "warning", "preview")
        release()
    }

    fun release() {
        val instance = player
        player = null
        playing = false
        prepared = false
        instance?.release()
        surface?.release()
        surface = null
        audio?.abandonAudioFocusRequest(focus)
    }

    fun pause() {
        if (!playing) return
        playing = false
        runCatching { player?.pause() }
        audio?.abandonAudioFocusRequest(focus)
    }

    fun toggle() {
        val instance = player ?: return
        if (playing) return pause()
        if (!prepared) return
        try {
            if (audio != null && audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                app.toast(app.t("无法获取音频焦点，请稍后重试", "Audio is busy. Try again shortly."))
                return
            }
            if (duration > 0 && position >= duration) seek(0)
            instance.start()
            playing = true
        } catch (e: Exception) {
            fail(e.message.orEmpty())
        }
    }

    fun seek(ms: Int) {
        if (!prepared || duration <= 0) return
        position = ms.coerceIn(0, duration)
        runCatching { player?.seekTo(position.toLong(), MediaPlayer.SEEK_CLOSEST) }
            .onFailure { fail(it.message.orEmpty()) }
    }

    fun tick() {
        if (playing) position = runCatching { player?.currentPosition ?: position }.getOrDefault(position).coerceAtLeast(0)
    }

    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
        surface?.release()
        surface = Surface(texture)
        player?.setSurface(surface)
        if (prepared && !playing) seek(position)
    }

    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        pause()
        player?.setSurface(null)
        surface?.release()
        surface = null
        return true
    }
    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit
    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
}

/** Keep extraction scoped to this preview, including when the source or trim points change. */
private suspend fun extractProjectAudio(app: MobileApp, item: MediaItem, output: File, start: Double, end: Double) {
    withContext(Dispatchers.IO) {
        val binary = File(app.context.applicationInfo.nativeLibraryDir, "libffmpeg.so")
        val args = projectAudioArgs(File(item.path), output, start, end)
        val process = ProcessBuilder(listOf(binary.absolutePath) + args).redirectErrorStream(true)
            .redirectOutput(File("/dev/null")).start()
        try {
            val code = withTimeoutOrNull(30_000L) {
                while (process.isAlive) delay(60)
                process.exitValue()
            }
            check(code == 0 && output.length() in 1L..PROJECT_AUDIO_LIMIT) { "Audio preview failed (exit=$code)" }
        } finally {
            if (process.isAlive) process.destroyForcibly()
        }
    }
}

/** Use the same bounded preview for the extract-audio editor and unsupported source codecs. */
@Composable
internal fun ProjectAudioPreview(app: MobileApp, item: MediaItem, startSeconds: Double, endSeconds: Double) {
    key(item.path, startSeconds, endSeconds) {
        var active by remember { mutableStateOf(false) }
        var preparing by remember { mutableStateOf(false) }
        var failed by remember { mutableStateOf(false) }
        val valid = startSeconds.isFinite() && endSeconds.isFinite() && startSeconds >= 0 && endSeconds > startSeconds
        if (active) {
            val lifecycle = LocalLifecycleOwner.current.lifecycle
            val output = remember { File(app.context.cacheDir, "preview-${uid()}.m4a") }
            val preview = remember { ProjectPlayer(app, item.copy(path = output.path, kind = "audio")) }
            DisposableEffect(lifecycle, preview) {
                val observer = LifecycleEventObserver { _, event ->
                    if (event == Lifecycle.Event.ON_PAUSE) {
                        preview.pause()
                        active = false
                    }
                }
                lifecycle.addObserver(observer)
                onDispose {
                    lifecycle.removeObserver(observer)
                    preview.release()
                }
            }
            LaunchedEffect(preview) {
                try {
                    extractProjectAudio(app, item, output, startSeconds, endSeconds)
                    if (!active || !lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return@LaunchedEffect
                    preview.prepare(0)
                    val ready = withTimeoutOrNull(10_000L) {
                        snapshotFlow { preview.prepared || preview.failed }.first { it }
                    }
                    check(ready == true && !preview.failed) { "Audio preview decoder unavailable" }
                    if (!active || !lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return@LaunchedEffect
                    preparing = false
                    preview.toggle()
                    snapshotFlow { preview.playing }.first { !it }
                    failed = preview.failed
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (e: Exception) {
                    failed = true
                    app.log("${item.name}: ${e.message}", "warning", "preview")
                } finally {
                    active = false
                    withContext(NonCancellable + Dispatchers.IO) { output.delete() }
                }
            }
        }
        LiquidOutlinedButton(onClick = {
            failed = false
            preparing = !active
            active = !active
        }, enabled = valid) {
            Text(when {
                !active -> app.t("试听音轨（最多 30 秒）", "Preview audio (up to 30 s)")
                preparing -> app.t("取消提取", "Cancel extraction")
                else -> app.t("停止试听", "Stop preview")
            })
        }
        if (active && preparing) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (!valid || failed) Text(
            if (!valid) app.t("请选择有效的试听范围", "Select a non-empty preview range")
            else app.t("试听失败，请检查文件是否包含音轨。", "Preview failed. Check that this file has an audio track."),
            color = MaterialTheme.colorScheme.error
        )
    }
}

@Composable
internal fun ProjectPlayback(app: MobileApp, item: MediaItem) {
    var attempt by remember { mutableIntStateOf(0) }
    var resumeAt by rememberSaveable(item.path) { mutableIntStateOf(0) }
    val playback = remember(item.path, attempt) { ProjectPlayer(app, item) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(playback, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE) playback.pause()
        }
        lifecycle.addObserver(observer)
        playback.prepare(resumeAt)
        onDispose {
            lifecycle.removeObserver(observer)
            playback.release()
        }
    }
    LaunchedEffect(playback, playback.playing) {
        while (isActive && playback.playing) {
            playback.tick()
            resumeAt = playback.position
            delay(250)
        }
    }
    if (playback.failed) {
        ProjectThumbnail(app, item, Modifier.fillMaxWidth().height(148.dp))
        Text(app.t("系统播放器无法播放此格式。可使用其他应用打开或先转码。",
            "The system player could not play this format. Open it in another app or transcode it."),
            color = MaterialTheme.colorScheme.error)
        val start = (resumeAt / 1000.0).takeIf { it < item.projectSeconds } ?: 0.0
        ProjectAudioPreview(app, item, start, item.projectSeconds.takeIf { it > start } ?: (start + 30.0))
        TextButton(onClick = { app.open(File(item.path)) }) { Text(app.t("用其他应用打开", "Open in another app")) }
        TextButton(onClick = { attempt++ }) { Text(app.t("重试播放", "Retry playback")) }
        return
    }
    if (item.kind == "video") {
        Box(Modifier.fillMaxWidth().heightIn(max = 380.dp).clip(MaterialTheme.shapes.medium), contentAlignment = Alignment.Center) {
            key(playback) {
                AndroidView(factory = { context -> TextureView(context).apply { surfaceTextureListener = playback } },
                    modifier = Modifier.aspectRatio(playback.ratio))
            }
            if (!playback.prepared) AppCircularProgressIndicator()
        }
    } else {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            ProjectThumbnail(app, item, Modifier.size(128.dp))
            if (!playback.prepared) AppCircularProgressIndicator()
        }
    }
    var dragging by remember(playback) { mutableStateOf<Float?>(null) }
    val duration = playback.duration
    val position = dragging ?: playback.position.toFloat()
    val seekLabel = app.t("播放位置", "Playback position")
    AppSlider(value = position.coerceIn(0f, duration.toFloat()),
        onValueChange = { dragging = it },
        modifier = Modifier.fillMaxWidth(),
        contentDescription = seekLabel,
        valueRange = 0f..duration.coerceAtLeast(1).toFloat(), enabled = duration > 0 && playback.prepared,
        onValueChangeFinished = {
            dragging?.let { playback.seek(it.toInt()); resumeAt = playback.position }
            dragging = null
        })
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        Text(projectTime(position / 1000.0), style = MaterialTheme.typography.labelMedium)
        Text(if (duration > 0) projectTime(duration / 1000.0) else "—", style = MaterialTheme.typography.labelMedium)
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
        LiquidIconButton(onClick = { playback.seek(playback.position - 10_000); resumeAt = playback.position }, enabled = duration > 0) {
            Icon(Icons.Outlined.Replay10, app.t("后退 10 秒", "Back 10 seconds"))
        }
        LiquidActionButton(onClick = playback::toggle, enabled = playback.prepared, modifier = Modifier.heightIn(min = 52.dp)) {
            if (playback.playing) Icon(Icons.Outlined.Pause, app.t("暂停", "Pause"))
            else Icon(Icons.Outlined.PlayArrow, app.t("播放", "Play"))
        }
        LiquidIconButton(onClick = { playback.seek(playback.position + 10_000); resumeAt = playback.position }, enabled = duration > 0) {
            Icon(Icons.Outlined.Forward10, app.t("前进 10 秒", "Forward 10 seconds"))
        }
    }
}
