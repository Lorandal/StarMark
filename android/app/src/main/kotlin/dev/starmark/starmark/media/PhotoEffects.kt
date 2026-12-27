package dev.starmark.starmark.media

import dev.starmark.starmark.geometry.PhotoLimits

import android.graphics.*
import dev.starmark.starmark.storage.PrivateFiles
import java.io.File
import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Off-screen backgrounds share the same bounded GPU readback and private PNG writer. */
internal class PhotoEffects(
    private val files: PrivateFiles,
    private val vendorBlur: (Bitmap, Boolean, Float, Boolean) -> Bitmap?,
) {
    private fun writeBackground(output: Bitmap): String {
        val file = File(files.baseDir, "blur-${UUID.randomUUID()}.png")
        try {
            file.outputStream().use { check(output.compress(Bitmap.CompressFormat.PNG, 100, it)) }
            return file.path
        } catch (error: Throwable) {
            file.delete()
            throw error
        } finally {
            output.recycle()
        }
    }

    fun xiaomiBlur(args: Map<*, *>, glass: Boolean = false): String? {
        val tone = args["tone"] as? String
        require(tone == "light" || tone == "dark") { "无效模糊颜色" }
        val source = files.resolve(args["path"] as String)
        val custom = args["custom"] == true
        val customRadius = ((args["radius"] as? Number)?.toFloat() ?: .035f) * (4f / .035f)
        if (!glass && custom) require(customRadius.isFinite() && customRadius >= 0f) { "无效模糊半径" }
        val bitmap = decodeOriented(source, (args["orientation"] as? Number)?.toInt() ?: 1, 1600)
        try {
            // Offline View glass has an implicit vendor zoom (about 1.07x on
            // the reference device). Use explicit cover coordinates and the
            // same current portable soft-glass recipe on every photo backend.
            val output = (if (glass) PortablePhotoGlass.render(bitmap,
                (args["width"] as Number).toInt(), (args["height"] as Number).toInt(), tone == "light")
                else runCatching { vendorBlur(bitmap, tone == "light",
                    if (custom) customRadius.coerceIn(.1f, 64f) else 4f, !custom) }.getOrNull()
                ?: PortablePhotoGlass.render(bitmap,
                    (args["width"] as Number).toInt(), (args["height"] as Number).toInt(), tone == "light", glass,
                    radius = if (custom) ((args["radius"] as? Number)?.toFloat() ?: .035f) else .012f, applyTone = !custom))
                ?: return null
            return writeBackground(output)
        } finally {
            bitmap.recycle()
        }
    }

    fun blur(args: Map<*, *>): String {
        val source = files.resolve(args["path"] as String)
        val width = (args["width"] as Number).toInt()
        val height = (args["height"] as Number).toInt()
        require(PhotoLimits.validSize(width, height)) { "无效背景尺寸" }
        val factor = min(1.0, 1400.0 / max(width, height))
        val w = max(1, (width * factor).roundToInt())
        val h = max(1, (height * factor).roundToInt())
        val node = RenderNode("starmark-image-blur").apply { setPosition(0, 0, w, h) }
        val bitmap = decodeOriented(source, (args["orientation"] as? Number)?.toInt() ?: 1, 1600)
        try {
            val scale = max(w.toFloat() / bitmap.width, h.toFloat() / bitmap.height)
            val bounds = RectF(
                (w - bitmap.width * scale) / 2, (h - bitmap.height * scale) / 2,
                (w + bitmap.width * scale) / 2, (h + bitmap.height * scale) / 2,
            )
            val canvas = node.beginRecording()
            try {
                canvas.drawBitmap(bitmap, null, bounds, Paint(Paint.FILTER_BITMAP_FLAG))
            } finally {
                node.endRecording()
            }
            val radius = max(.1f, ((args["radius"] as? Number)?.toFloat() ?: .035f) * min(w, h))
            node.setRenderEffect(RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP))
            return writeBackground(PhotoMaterialBitmap.rasterize(node, w, h))
        } finally {
            node.discardDisplayList()
            bitmap.recycle()
        }
    }
}
