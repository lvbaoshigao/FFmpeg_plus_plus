package com.ffmpegpp.ffmpegpp_gui

import android.app.ActivityManager
import android.content.Context
import android.opengl.EGL14
import android.opengl.GLES20
import android.os.Process
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale

private fun readCpuTicks(): CpuTicks? = try {
    File("/proc/stat").useLines { lines -> parseCpuTicks(lines.firstOrNull { it.startsWith("cpu ") }) }
} catch (_: Exception) {
    null
}

private fun readMemory(context: Context): Pair<Long, Long>? = try {
    val manager = checkNotNull(context.getSystemService(ActivityManager::class.java))
    val memory = ActivityManager.MemoryInfo()
    manager.getMemoryInfo(memory)
    if (memory.totalMem <= 0L) null else (memory.totalMem - memory.availMem).coerceAtLeast(0L) to memory.totalMem
} catch (_: Exception) {
    null
}

private val gpuFiles by lazy {
    buildList {
        add(File("/sys/class/kgsl/kgsl-3d0/gpu_busy_percentage"))
        add(File("/sys/devices/virtual/kgsl/kgsl-3d0/gpu_busy_percentage"))
        add(File("/sys/kernel/gpu/gpu_busy"))
        add(File("/sys/kernel/ged/hal/gpu_utilization"))
        runCatching {
            File("/sys/devices/platform").listFiles()?.forEach { dir ->
                if (dir.name.contains("gpu", true) || dir.name.contains("mali", true)) {
                    add(File(dir, "utilisation"))
                    add(File(dir, "gpu_busy"))
                }
            }
        }
    }.filter { runCatching { it.canRead() }.getOrDefault(false) }
}

private fun readGpuPercent() = gpuFiles.firstNotNullOfOrNull { file ->
    runCatching { file.bufferedReader().use { parseGpuPercent(it.readLine()) } }.getOrNull()
}

/** Query the actual OpenGL renderer once; do not label the SoC identifier as a GPU model. */
private fun readGpuRenderer(): String? {
    val display = try { EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY) } catch (_: Exception) { return null }
    if (display == EGL14.EGL_NO_DISPLAY) return null
    var initialized = false
    var context: android.opengl.EGLContext? = null
    var surface: android.opengl.EGLSurface? = null
    return try {
        val version = IntArray(2)
        if (!EGL14.eglInitialize(display, version, 0, version, 1)) return null
        initialized = true
        val configs = arrayOfNulls<android.opengl.EGLConfig>(1)
        val count = IntArray(1)
        val attributes = intArrayOf(
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE,
        )
        if (!EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0) || count[0] == 0) return null
        val config = configs[0] ?: return null
        context = EGL14.eglCreateContext(
            display, config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
        )
        if (context == null || context == EGL14.EGL_NO_CONTEXT) return null
        surface = EGL14.eglCreatePbufferSurface(
            display, config, intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0,
        )
        if (surface == null || surface == EGL14.EGL_NO_SURFACE ||
            !EGL14.eglMakeCurrent(display, surface, surface, context)) return null
        GLES20.glGetString(GLES20.GL_RENDERER)?.takeIf(String::isNotBlank)
    } catch (_: Exception) {
        null
    } finally {
        if (initialized) {
            try { EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT) } catch (_: Exception) {}
            surface?.let { try { EGL14.eglDestroySurface(display, it) } catch (_: Exception) {} }
            context?.let { try { EGL14.eglDestroyContext(display, it) } catch (_: Exception) {} }
            try { EGL14.eglTerminate(display) } catch (_: Exception) {}
        }
    }
}

private val gpuRenderer by lazy { readGpuRenderer() }

// Some Android builds hide aggregate counters. Include FFmpeg processes belonging to this UID.
private fun appCpuMillis(): Long? = runCatching {
    val hz = Os.sysconf(OsConstants._SC_CLK_TCK).takeIf { it > 0 } ?: return null
    val uid = Process.myUid()
    var found = false
    var total = 0L
    File("/proc").listFiles()?.forEach { dir ->
        if (dir.name.toIntOrNull() == null) return@forEach
        val ticks = runCatching {
            if (Os.stat(dir.path).st_uid != uid) return@forEach
            processCpuTicks(File(dir, "stat").readText())
        }.getOrNull() ?: return@forEach
        total += ticks
        found = true
    }
    if (found) total * 1000 / hz else null
}.getOrNull()

private data class SystemReading(
    val cpu: Double? = null,
    val application: Boolean = false,
    val memory: Pair<Long, Long>? = null,
    val gpu: Double? = null,
    val renderer: String? = null,
)

private class SystemSampler {
    private var appOnly = false
    private var baseline: CpuTicks? = null
    private var processBaseline: Pair<Long, Long>? = null
    private var processOnly = false

    fun read(context: Context, details: Boolean): SystemReading {
        val current = if (appOnly) null else readCpuTicks()
        val load = if (current != null) {
            val percent = cpuPercent(baseline, current)
            baseline = current
            percent
        } else {
            appOnly = true
            val uptime = SystemClock.elapsedRealtime()
            val all = if (processOnly) null else appCpuMillis()
            if (all == null && !processOnly) {
                processOnly = true
                processBaseline = null
            }
            val clock = all ?: Process.getElapsedCpuTime()
            val previous = processBaseline
            processBaseline = uptime to clock
            val cores = Runtime.getRuntime().availableProcessors().coerceAtLeast(1)
            if (previous == null || previous.first >= uptime || previous.second > clock) null
            else (100.0 * (clock - previous.second) / (uptime - previous.first) / cores).coerceIn(0.0, 100.0)
        }
        return SystemReading(load, appOnly, readMemory(context), readGpuPercent(), if (details) gpuRenderer else null)
    }
}

@Composable
internal fun SystemMonitorPanel(app: MobileApp) {
    Panel {
        Text(app.t("系统监控", "System monitor"), style = MaterialTheme.typography.titleMedium)
        SystemMonitorReadings(app)
    }
}

@Composable
private fun rememberSystemReading(app: MobileApp, details: Boolean): State<SystemReading> {
    val foreground = LocalWindowInfo.current.isWindowFocused
    return produceState(SystemReading(), app.context, foreground, details) {
        if (!foreground) return@produceState
        val sampler = SystemSampler()
        var first = true
        while (isActive) {
            value = withContext(Dispatchers.IO) { sampler.read(app.context, details) }
            delay(if (first) 400L else 2_000L)
            first = false
        }
    }
}

// The queue composes either the summary or the full panel. Only the expanded
// monitor queries the GPU model, which requires creating an EGL context.
@Composable
internal fun QueueMonitorSummary(app: MobileApp, expand: () -> Unit) {
    val reading by rememberSystemReading(app, details = false)
    val open = app.t("展开系统监控", "Expand system monitor")
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 12.dp).clip(MaterialTheme.shapes.small)
        .clickable(role = Role.Button, onClickLabel = open, onClick = expand).padding(horizontal = 8.dp)) {
        val stacked = maxWidth < with(LocalDensity.current) { 364.sp.toDp() }
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            val cpu = if (reading.application) app.t("应用 CPU", "App CPU") else "CPU"
            ResourceValue(cpu, compactPercent(reading.cpu), stacked, Modifier.weight(1f))
            ResourceValue(app.t("内存", "RAM"), compactMemory(reading.memory?.first), stacked, Modifier.weight(1f))
            ResourceValue("GPU", compactPercent(reading.gpu), stacked, Modifier.weight(1f))
        }
    }
}

internal fun compactPercent(value: Double?): String = value?.takeIf { it in 0.0..100.0 }
    ?.let { "%.0f%%".format(Locale.ROOT, it) } ?: "—"

internal fun compactMemory(used: Long?): String = used?.takeIf { it >= 0L }
    ?.let { "%.1f GiB".format(Locale.ROOT, it / 1073741824.0) } ?: "—"

@Composable
private fun ResourceValue(label: String, value: String, stacked: Boolean, modifier: Modifier) {
    val name = @Composable {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    val amount = @Composable {
        Text(value, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
    }
    if (stacked) Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        name()
        amount()
    } else Row(modifier, verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
        name()
        amount()
    }
}

@Composable
internal fun SystemMonitorReadings(app: MobileApp) {
    val sample by rememberSystemReading(app, details = true)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        MonitorValue(if (sample.application) app.t("应用 CPU", "App CPU") else app.t("系统 CPU", "System CPU"), sample.cpu)
        val memory = sample.memory
        val memPercent = memory?.let { (used, total) -> used * 100.0 / total }
        val amounts = memory?.let { (used, total) ->
            "%.1f / %.1f GiB".format(Locale.ROOT, used / 1073741824.0, total / 1073741824.0)
        }
        MonitorValue(app.t("内存", "Memory"), memPercent, amounts)
        MonitorValue("GPU", sample.gpu, sample.renderer)
        Text(app.t("每 2 秒采样。系统未提供的指标显示为 —。", "Sampled every 2 seconds. Unavailable metrics show —."),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun MonitorValue(label: String, percent: Double?, detail: String? = null) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(label, Modifier.weight(1f), style = MaterialTheme.typography.labelLarge)
        Text(percent?.let { "%.1f%%".format(Locale.ROOT, it) } ?: "—", style = MaterialTheme.typography.labelLarge)
    }
    if (percent != null) AppLinearProgressIndicator(progress = { (percent / 100).toFloat().coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
    if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}
