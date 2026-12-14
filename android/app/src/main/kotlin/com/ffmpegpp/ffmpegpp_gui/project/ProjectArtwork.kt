package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.os.Build
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

private val artworkSlots = Semaphore(2)
private val artworkCache = object : LruCache<String, Bitmap>(12 * 1024 * 1024) {
    override fun sizeOf(key: String, value: Bitmap): Int = value.allocationByteCount
}

private fun sampledImage(edge: Int, decode: (BitmapFactory.Options) -> Bitmap?): Bitmap? {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    decode(options)
    if (options.outWidth < 1 || options.outHeight < 1) return null
    options.inJustDecodeBounds = false
    val longest = maxOf(options.outWidth, options.outHeight)
    while (longest / options.inSampleSize.coerceAtLeast(1) > edge) {
        options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
    }
    return decode(options)
}

private fun readArtwork(item: MediaItem, edge: Int): Bitmap? {
    if (item.kind == "image") {
        val image = sampledImage(edge) { BitmapFactory.decodeFile(item.path, it) } ?: return null
        val orientation = runCatching {
            ExifInterface(item.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)
        val transform = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> transform.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> transform.postRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> transform.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { transform.postRotate(90f); transform.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> transform.postRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { transform.postRotate(-90f); transform.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> transform.postRotate(-90f)
            else -> return image
        }
        return Bitmap.createBitmap(image, 0, 0, image.width, image.height, transform, true)
    }
    val retriever = MediaMetadataRetriever()
    try {
        retriever.setDataSource(item.path)
        if (item.kind == "audio") {
            val bytes = retriever.embeddedPicture ?: return null
            return sampledImage(edge) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size, it) }
        }
        if (Build.VERSION.SDK_INT >= 27) {
            return retriever.getScaledFrameAtTime(-1, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, edge, edge)
        }
        val original = retriever.frameAtTime ?: return null
        val factor = (edge.toFloat() / maxOf(original.width, original.height)).coerceAtMost(1f)
        return Bitmap.createScaledBitmap(original, (original.width * factor).toInt().coerceAtLeast(1),
            (original.height * factor).toInt().coerceAtLeast(1), true)
    } finally {
        retriever.release()
    }
}

/** Native fallback for formats not understood by BitmapFactory / MediaMetadataRetriever. */
private suspend fun extractStill(app: MobileApp, item: MediaItem, edge: Int): Bitmap? {
    val frame = File(app.context.cacheDir, "preview-${uid()}.jpg")
    return try {
        app.backend.request("extract_frame", JSONObject().put("input", item.path).put("time", 0).put("output", frame.path))
        sampledImage(edge) { BitmapFactory.decodeFile(frame.path, it) }
    } finally {
        frame.delete()
    }
}

internal suspend fun projectArtwork(app: MobileApp, item: MediaItem, edge: Int): Bitmap? {
    val cacheKey = "${item.id}:${item.path}:${item.kind}:$edge"
    val cached = edge <= 512
    if (cached) artworkCache.get(cacheKey)?.let { return it }
    return artworkSlots.withPermit {
        withContext(Dispatchers.IO) {
            val bitmap = runCatching { readArtwork(item, edge) }.getOrNull() ?: if (item.kind != "audio") {
                try {
                    // The native worker may finish after a scrolled-off row is disposed. Hold the
                    // permit until the worker commits the file and the finally block deletes it.
                    withContext(NonCancellable) { extractStill(app, item, edge) }
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (_: Exception) {
                    null
                }
            } else null
            if (cached && bitmap != null) artworkCache.put(cacheKey, bitmap)
            bitmap
        }
    }
}

@Composable
internal fun ProjectThumbnail(app: MobileApp, item: MediaItem, modifier: Modifier) {
    key(item.id, item.path, item.kind) {
        val artwork by produceState<Bitmap?>(null) { value = projectArtwork(app, item, 320) }
        Box(modifier.clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.surfaceContainerHighest),
            contentAlignment = Alignment.Center) {
            val image = artwork
            if (image == null) {
                val icon = when (item.kind) {
                    "image" -> Icons.Outlined.Image
                    "audio" -> Icons.Outlined.MusicNote
                    else -> Icons.Outlined.Movie
                }
                Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                Image(image.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
        }
    }
}
