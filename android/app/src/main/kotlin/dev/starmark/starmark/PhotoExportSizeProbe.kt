package dev.starmark.starmark

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import java.io.File
import java.io.OutputStream

/** Measures JPEG entropy on a bounded grid of the actual camera pixels once per photo. */
internal object PhotoExportSizeProbe {
    fun measure(source: File, qualityLevels: List<*>): Map<String, Any> {
        val qualities = qualityLevels.map { (it as Number).toInt() }
        require(qualities.size in 2..16 && qualities.all { it in 1..100 } &&
            qualities.zipWithNext().all { (a,b) -> a < b })
        val container = PhotoContainers.inspect(source)
        val result = mutableMapOf<String, Any>(
            "sourceBytes" to (container.reversible?.originalRange?.length ?: source.length()),
            "motionBytes" to (container.motion?.range?.length ?: 0L),
        )
        if (container.jpegEnd > 0 && container.jpegEnd < source.length()) {
            // Cameras may have proprietary trailers unrelated to HDR.
            result["gainmapBytes"] = try { PhotoContainers.gainmapImageRange(source)?.length ?: 0L }
                catch (_: PhotoContainerException) { 0L }
        }
        @Suppress("DEPRECATION")
        val decoder = try { BitmapRegionDecoder.newInstance(source.path, false) }
            catch (_: Exception) { null }
        if (decoder != null) {
            try {
                val measured = measureGrid(decoder.width, decoder.height, qualities) { area ->
                    try { decoder.decodeRegion(area, null) } catch (_: IllegalArgumentException) { null }
                }
                if (measured != null) {
                    result.putAll(measured)
                    return result
                }
            } finally { decoder.recycle() }
        }
        // Some HEIF variants support only whole-image decoding. Keep this
        // fallback bounded as well, even for a 200 MP source.
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, options)
        if (options.outWidth <= 0 || options.outHeight <= 0) return result
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 768) options.inSampleSize *= 2
        val preview = BitmapFactory.decodeFile(source.path, options) ?: return result
        try {
            val measured = measureGrid(preview.width, preview.height, qualities) { area ->
                // The sampler owns its patches; it must never recycle preview itself.
                Bitmap.createBitmap(area.width(), area.height(), Bitmap.Config.ARGB_8888).also {
                    Canvas(it).drawBitmap(preview, area, Rect(0,0,it.width,it.height), null)
                }
            }
            if (measured != null) result.putAll(measured)
        } finally { preview.recycle() }
        return result
    }

    private fun measureGrid(width: Int, height: Int, qualities: List<Int>,
        read: (Rect) -> Bitmap?): Map<String, Any>? {
        val w = (width / 3).coerceIn(1, 64)
        val h = (height / 3).coerceIn(1, 64)
        val native = Bitmap.createBitmap(w * 3, h * 3, Bitmap.Config.ARGB_8888)
        val reduced = Bitmap.createBitmap(native.width, native.height, Bitmap.Config.ARGB_8888)
        try {
            val fullCanvas = Canvas(native).apply { drawColor(Color.WHITE) }
            val smallCanvas = Canvas(reduced).apply { drawColor(Color.WHITE) }
            val paint = Paint(Paint.FILTER_BITMAP_FLAG)
            val patchW = minOf(w * 3, width)
            val patchH = minOf(h * 3, height)
            for (y in 0..2) for (x in 0..2) {
                val left = ((2*x+1) * width / 6 - patchW / 2).coerceIn(0, width-patchW)
                val top = ((2*y+1) * height / 6 - patchH / 2).coerceIn(0, height-patchH)
                val patch = read(Rect(left, top, left + patchW, top + patchH)) ?: return null
                try {
                    val dest = Rect(x*w, y*h, (x+1)*w, (y+1)*h)
                    val dx = (patch.width - w) / 2; val dy = (patch.height - h) / 2
                    fullCanvas.drawBitmap(patch, Rect(dx, dy, dx+w, dy+h), dest, paint)
                    smallCanvas.drawBitmap(patch, null, dest, paint)
                } finally { patch.recycle() }
            }
            val blank = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
            try {
                val header = jpegLength(blank, 90)
                fun rates(image: Bitmap) = qualities.map { q ->
                    ((jpegLength(image, q) - header).toDouble() / (image.width * image.height)).coerceAtLeast(.004)
                }
                return mapOf("jpegBytesPerPixel" to rates(native), "reducedJpegBytesPerPixel" to rates(reduced))
            } finally { blank.recycle() }
        } finally { native.recycle(); reduced.recycle() }
    }

    private fun jpegLength(image: Bitmap, quality: Int): Long {
        var length = 0L
        val counter = object : OutputStream() {
            override fun write(value: Int) { length++ }
            override fun write(buffer: ByteArray, offset: Int, count: Int) { length += count }
        }
        check(image.compress(Bitmap.CompressFormat.JPEG, quality, counter)) { "无法估算 JPEG 体积" }
        return length
    }
}
