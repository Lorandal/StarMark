package dev.starmark.starmark

import android.graphics.*
import dev.starmark.starmark.geometry.PhotoLimits
import android.os.Build
import java.io.File

/** Compose in the decoded original's ICC space, as the OEM bitmap pipeline does.
 * The Flutter layer is premultiplied sRGB; Canvas converts only its decoration pixels.
 */
internal object PhotoCompositor {
    fun compose(source: File, layer: Bitmap, rect: Rect, orientation: Int, background: Bitmap? = null, decodeEdge: Int? = null, linear: Boolean = false): Bitmap {
        require(!rect.isEmpty && rect.left >= 0 && rect.top >= 0 &&
            rect.right <= layer.width && rect.bottom <= layer.height)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0 &&
            bounds.outWidth.toLong() * bounds.outHeight <= if (decodeEdge == null) PhotoLimits.BITMAP_PIXELS else PhotoLimits.SOURCE_PIXELS) { "原图尺寸超出导出范围" }
        // On Display P3, bypassing the original colour-managed Canvas draw can change
        // channel samples even at 1:1. Keep that draw for every non-sRGB or unknown ICC.
        val srgb = ColorSpace.get(ColorSpace.Named.SRGB)
        val direct = !linear && decodeEdge == null && background == null && orientation in 0..1 &&
            bounds.outColorSpace == srgb &&
            bounds.outMimeType == "image/jpeg" && layer.width == bounds.outWidth && layer.height == bounds.outHeight &&
            rect.left == 0 && rect.top == 0 && rect.right == layer.width && rect.bottom == layer.height
        val original = BitmapFactory.decodeFile(source.path, BitmapFactory.Options().apply {
            inMutable = direct
            inPreferredConfig = if (linear) Bitmap.Config.RGBA_F16 else Bitmap.Config.ARGB_8888
            inSampleSize = if (decodeEdge == null) PhotoTransform.sourceSampleSize(bounds.outWidth, bounds.outHeight, rect, orientation) else 1
            if (decodeEdge != null) {
                require(decodeEdge in 1..4096)
                while (maxOf(bounds.outWidth,bounds.outHeight)/inSampleSize.coerceAtLeast(1) > decodeEdge) inSampleSize = inSampleSize.coerceAtLeast(1)*2
            }
        }) ?: error("原图无法解码")
        var reused = false
        try {
            // Compose the SDR base only. HDR is attached once after decoration compositing.
            if (Build.VERSION.SDK_INT >= 34 && original.hasGainmap()) original.setGainmap(null)
            // The decode is private to this export. Without scaling, framing, alpha or a color
            // conversion, an opaque JPEG already contains the entire destination background.
            if (direct && original.isMutable && !original.hasAlpha() && original.colorSpace == srgb &&
                original.config == Bitmap.Config.ARGB_8888 && original.width == layer.width && original.height == layer.height) {
                Canvas(original).drawBitmap(layer, 0f, 0f, Paint(Paint.DITHER_FLAG))
                reused = true
                return original
            }
            val outputSpace = original.colorSpace ?: ColorSpace.get(ColorSpace.Named.SRGB)
            val target = Bitmap.createBitmap(layer.width, layer.height,
                if (linear) Bitmap.Config.RGBA_F16 else Bitmap.Config.ARGB_8888,
                false, if (linear) ColorSpace.get(ColorSpace.Named.LINEAR_EXTENDED_SRGB) else outputSpace)
            try {
                val matrix = PhotoTransform.sourceMatrix(original.width, original.height, rect, orientation)
                Canvas(target).apply {
                    drawColor(Color.WHITE)
                    background?.let {
                        // Outside the photo the decoration already contains the background.
                        // Compositing it twice would darken translucent OEM materials.
                        save()
                        clipRect(rect)
                        drawBitmap(it, 0f, 0f, null)
                        restore()
                    }
                    drawBitmap(original, matrix, Paint(Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG))
                    drawBitmap(layer, 0f, 0f, Paint(Paint.DITHER_FLAG))
                }
                if (!linear) return target
                // Convert actual pixel values back to the original output ICC
                // space after linear blending. Never relabel sRGB pixels as P3.
                val converted = Bitmap.createBitmap(target.width, target.height,
                    Bitmap.Config.RGBA_F16, false, outputSpace)
                try { Canvas(converted).drawBitmap(target, 0f, 0f, Paint(Paint.DITHER_FLAG)) }
                catch (failure: Throwable) { converted.recycle(); throw failure }
                target.recycle()
                return converted
            } catch (failure: Throwable) { target.recycle(); throw failure }
        } finally { if (!reused) original.recycle() }
    }
}
