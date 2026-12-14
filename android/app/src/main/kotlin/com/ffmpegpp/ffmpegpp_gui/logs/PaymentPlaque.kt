package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.sin

/** The app's fixed, embedded GLB v2 plaque: a metal frame and two planar, unlit print faces. */
internal class PaymentPlaque private constructor(
    private val frame: FloatArray,
    private val indices: IntArray,
    private val wechat: Bitmap,
    private val alipay: Bitmap,
    private val halfWidth: Float,
    private val halfHeight: Float,
    private val printDepth: Float,
) {
    private val projected = FloatArray(frame.size / 3 * 2)
    private val source = FloatArray(8)
    private val target = FloatArray(8)
    private val edge = Path()
    private val transform = Matrix()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    fun draw(canvas: Canvas, width: Float, height: Float, yaw: Float, pitch: Float, zoom: Float) {
        if (width <= 0 || height <= 0) return
        val cy = cos(yaw)
        val sy = sin(yaw)
        val cp = cos(pitch)
        val sp = sin(pitch)
        val camera = .42f
        val scale = minOf(width * .82f / .094f, height * .84f / .139f) * zoom * camera
        fun project(x: Float, y: Float, z: Float, out: FloatArray, offset: Int) {
            val rx = cy * x + sy * z
            val rz = -sy * x + cy * z
            val ry = cp * y - sp * rz
            val depth = sp * y + cp * rz
            val factor = scale / (camera - depth).coerceAtLeast(.08f)
            out[offset] = width / 2 + rx * factor
            out[offset + 1] = height / 2 - ry * factor
        }
        for (i in frame.indices step 3) project(frame[i], frame[i + 1], frame[i + 2], projected, i / 3 * 2)
        edge.rewind()
        for (i in indices.indices step 3) {
            val a = indices[i] * 2
            val b = indices[i + 1] * 2
            val c = indices[i + 2] * 2
            val area = (projected[b] - projected[a]) * (projected[c + 1] - projected[a + 1]) -
                (projected[b + 1] - projected[a + 1]) * (projected[c] - projected[a])
            if (area >= 0f) continue
            edge.moveTo(projected[a], projected[a + 1])
            edge.lineTo(projected[b], projected[b + 1])
            edge.lineTo(projected[c], projected[c + 1])
            edge.close()
        }
        // One silhouette for the reflective frame avoids seams between adjacent triangles.
        paint.shader = LinearGradient(0f, 0f, width, height,
            intArrayOf(0xff687887.toInt(), 0xfff1f4f9.toInt(), 0xff8a99a7.toInt(), 0xffd5dce2.toInt()),
            null, Shader.TileMode.CLAMP)
        canvas.drawPath(edge, paint)
        paint.shader = null
        val facing = camera * cy * cp
        if (kotlin.math.abs(facing) <= printDepth) return
        val dir = if (facing > 0) 1f else -1f
        val bitmap = if (dir > 0) wechat else alipay
        val w = bitmap.width.toFloat()
        val h = bitmap.height.toFloat()
        for (i in 0 until 4) {
            val left = i == 0 || i == 3
            val top = i < 2
            source[2 * i] = if (left) 0f else w
            source[2 * i + 1] = if (top) 0f else h
            // The reverse print has a 180 degree Y rotation in the model.
            project(if (left) -halfWidth * dir else halfWidth * dir,
                if (top) halfHeight else -halfHeight, printDepth * dir, target, i * 2)
        }
        if (!transform.setPolyToPoly(source, 0, target, 0, 4)) return
        val save = canvas.save()
        try {
            canvas.concat(transform)
            edge.rewind()
            val radius = w * .007f / (halfWidth * 2)
            edge.addRoundRect(0f, 0f, w, h, radius, radius, Path.Direction.CW)
            canvas.clipPath(edge)
            canvas.drawBitmap(bitmap, 0f, 0f, paint)
        } finally { canvas.restoreToCount(save) }
    }

    companion object {
        /** Accept only the layouts actually used by payment-qr.glb. No external resources. */
        fun load(bytes: ByteArray): PaymentPlaque {
            require(bytes.size in 28..2_000_000)
            val input = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            require(input.int == 0x46546c67 && input.int == 2 && input.int == bytes.size)
            val jsonSize = input.int
            require(input.int == 0x4e4f534a && jsonSize in 1..input.remaining() - 8)
            val doc = JSONObject(String(bytes, input.position(), jsonSize, Charsets.UTF_8))
            input.position(input.position() + jsonSize)
            val binarySize = input.int
            require(input.int == 0x004e4942 && binarySize == input.remaining())
            val binaryStart = input.position()
            fun view(index: Int): ByteBuffer {
                val block = doc.getJSONArray("bufferViews").getJSONObject(index)
                require(block.getInt("buffer") == 0 && !block.has("byteStride"))
                val start = block.optInt("byteOffset", 0)
                val length = block.getInt("byteLength")
                require(start in 0..binarySize && length in 1..binarySize - start)
                return ByteBuffer.wrap(bytes, binaryStart + start, length).slice().order(ByteOrder.LITTLE_ENDIAN)
            }
            fun texture(name: String): Bitmap {
                val images = doc.getJSONArray("images")
                val info = (0 until images.length()).map { images.getJSONObject(it) }.single { it.getString("name") == name }
                val image = view(info.getInt("bufferView"))
                require(!info.has("uri") && info.getString("mimeType") == "image/png")
                return checkNotNull(BitmapFactory.decodeByteArray(bytes, image.arrayOffset(), image.remaining()))
            }
            val primitive = doc.getJSONArray("meshes").getJSONObject(0).getJSONArray("primitives").getJSONObject(0)
            val accessors = doc.getJSONArray("accessors")
            val positions = accessors.getJSONObject(primitive.getJSONObject("attributes").getInt("POSITION"))
            val faces = accessors.getJSONObject(primitive.getInt("indices"))
            require(positions.getInt("componentType") == 5126 && faces.getInt("componentType") == 5123)
            val points = view(positions.getInt("bufferView"))
            val triangles = view(faces.getInt("bufferView"))
            val count = positions.getInt("count")
            val size = faces.getInt("count")
            require(count in 3..50000 && points.remaining() == count * 12)
            require(size in 3..300000 && size % 3 == 0 && triangles.remaining() == size * 2)
            val xyz = FloatArray(count * 3) { points.float.also { require(it.isFinite()) } }
            val indices = IntArray(size) { (triangles.short.toInt() and 0xffff).also { require(it < count) } }
            val bounds = accessors.getJSONObject(3).getJSONArray("max")
            val depth = doc.getJSONArray("nodes").getJSONObject(2).getJSONArray("translation").getDouble(2)
            return PaymentPlaque(xyz, indices, texture("wechat"), texture("alipay"),
                bounds.getDouble(0).toFloat(), bounds.getDouble(1).toFloat(), depth.toFloat())
        }
    }
}
