package dev.starmark.starmark

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.Gainmap
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.os.Build
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.StaticOverlaySettings
import androidx.media3.effect.TextureOverlay
import java.io.Closeable
import kotlin.math.ceil
import kotlin.math.floor

/** Fixed and moving layers are separate GL textures. A new timestamp only uploads
 * the changed sprites, never the whole canvas, text, logo or live photo pixels. */
@androidx.annotation.OptIn(UnstableApi::class)
internal class MotionWatermarkOverlay(
    placement: MotionFrameGeometry.Placement,
    geometry: MotionFrameGeometry,
    private val durationUs: Long,
    displayP3: Boolean,
    private val hdr: Boolean,
) : Closeable {
    private val width = placement.width
    private val height = placement.height
    private val photo = RectF(
        geometry.photoX.toFloat() * width / geometry.canvasWidth,
        geometry.photoY.toFloat() * height / geometry.canvasHeight,
        (geometry.photoX + geometry.photoWidth).toFloat() * width / geometry.canvasWidth,
        (geometry.photoY + geometry.photoHeight).toFloat() * height / geometry.canvasHeight,
    )
    private val colorSpace = ColorSpace.get(if (displayP3) ColorSpace.Named.DISPLAY_P3 else ColorSpace.Named.SRGB)
    private val pixels = mutableListOf<Bitmap>()
    private val sprites = mutableListOf<Sprite>()
    private var pixelBudget = 16_000_000

    private fun surface(w: Int, h: Int): Bitmap {
        require(w > 0 && h > 0 && w.toLong() * h <= pixelBudget)
        pixelBudget -= w * h
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888, true, colorSpace)
        pixels.add(bitmap)
        if (hdr && Build.VERSION.SDK_INT >= 34) {
            val neutral = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.BLACK) }
            pixels.add(neutral)
            bitmap.setGainmap(Gainmap(neutral).apply {
                setRatioMin(1f, 1f, 1f)
                setRatioMax(1f, 1f, 1f)
                setGamma(1f, 1f, 1f)
                setEpsilonSdr(0f, 0f, 0f)
                setEpsilonHdr(0f, 0f, 0f)
                setDisplayRatioForFullHdr(2f)
                setMinDisplayRatioForHdrTransition(1f)
            })
        }
        return bitmap
    }

    fun effect(plan: MotionWatermarkPlan): OverlayEffect {
        val overlays = mutableListOf<TextureOverlay>()
        // Split a shared 32–48 MiB cache among concurrent tracks. It holds one
        // part (or strip) per track, separate from the fixed GL upload surfaces.
        val atlasBytes = (Runtime.getRuntime().maxMemory() / 8).coerceIn(32L shl 20, 48L shl 20)
        val trackPixels = (atlasBytes / 4 / plan.layers.count { it is MotionWatermarkPlan.Track }).toInt()
        var behindPhoto = true
        var fixed: Canvas? = null
        val filter = Paint(Paint.FILTER_BITMAP_FLAG)
        val frame = Rect(0, 0, width, height)
        for (layer in plan.layers) {
            when (layer) {
                MotionWatermarkPlan.Photo -> {
                    behindPhoto = false
                    fixed = null
                }
                is MotionWatermarkPlan.Plate -> {
                    val canvas = fixed ?: run {
                        val bitmap = surface(width, height)
                        overlays.add(BitmapOverlay.createStaticBitmapOverlay(bitmap))
                        Canvas(bitmap).also {
                            if (behindPhoto) it.clipOutRect(photo)
                            fixed = it
                        }
                    }
                    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(layer.file.path, options)
                    require(options.outWidth > 0 && options.outHeight > 0 &&
                        options.outWidth.toLong() * options.outHeight <= 32_000_000)
                    options.inJustDecodeBounds = false
                    options.inSampleSize = 1
                    while (options.outWidth / (2 * options.inSampleSize) >= width &&
                        options.outHeight / (2 * options.inSampleSize) >= height) options.inSampleSize *= 2
                    val decoded = requireNotNull(BitmapFactory.decodeFile(layer.file.path, options))
                    try { canvas.drawBitmap(decoded, null, frame, filter) } finally { decoded.recycle() }
                }
                is MotionWatermarkPlan.Track -> {
                    fixed = null
                    val sprite = Sprite(layer, behindPhoto, trackPixels)
                    sprites.add(sprite)
                    overlays.add(sprite)
                }
            }
        }
        // Prepare first textures before starting Media3's frame-processing thread.
        sprites.forEach { it.getBitmap(0) }
        return OverlayEffect(overlays)
    }

    private inner class Sprite(
        private val track: MotionWatermarkPlan.Track,
        behindPhoto: Boolean,
        private val pixelLimit: Int,
    ) :
        BitmapOverlay(), Closeable {
        private val left = floor(track.x * width).toInt().coerceAtLeast(0)
        private val top = floor(track.y * height).toInt().coerceAtLeast(0)
        private val right = ceil((track.x + track.width) * width).toInt().coerceAtMost(width)
        private val bottom = ceil((track.y + track.height) * height).toInt().coerceAtMost(height)
        private val bitmap = surface(right - left, bottom - top)
        private val canvas = Canvas(bitmap).apply {
            translate(-left.toFloat(), -top.toFloat())
            if (behindPhoto) clipOutRect(photo)
        }
        private val target = RectF(track.x * width, track.y * height,
            (track.x + track.width) * width, (track.y + track.height) * height)
        private val settings = StaticOverlaySettings.Builder()
            .setBackgroundFrameAnchor((left + right).toFloat() / width - 1, 1 - (top + bottom).toFloat() / height)
            .setAlphaScale(track.opacity)
            .build()
        private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        private val source = Rect()
        private var active: MotionWatermarkPlan.Part? = null
        private lateinit var window: MotionWatermarkPlan.Window
        private var decoder: BitmapRegionDecoder? = null
        private var strip: Bitmap? = null
        private var stripFirst = -1
        private var lastFrame = -1

        override fun getOverlaySettings(presentationTimeUs: Long) = settings

        private fun loadPart(part: MotionWatermarkPlan.Part) {
            close()
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(part.file.path, options)
            window = part.window(options.outWidth, options.outHeight,
                ceil(target.width()).toInt(), ceil(target.height()).toInt(), pixelLimit)
            if (window.rows == part.rows) {
                options.inJustDecodeBounds = false
                options.inSampleSize = window.sample
                val sheet = requireNotNull(BitmapFactory.decodeFile(part.file.path, options))
                strip = sheet
                require(sheet.width == window.cellWidth * part.columns && sheet.height == window.cellHeight * part.rows)
                stripFirst = 0
            } else {
                decoder = requireNotNull(BitmapRegionDecoder.newInstance(part.file.path))
            }
            active = part
        }

        @Synchronized
        override fun getBitmap(presentationTimeUs: Long): Bitmap {
            val index = track.frameAt(presentationTimeUs, durationUs)
            if (lastFrame == index) return bitmap
            try {
                val part = track.parts.last { index >= it.first }
                if (active !== part) loadPart(part)
                val cell = index - part.first
                val row = cell / part.columns
                val first = row / window.rows * window.rows
                // WebP crop origins use even coordinates, so include a preceding
                // scanline at odd boundaries and skip it when drawing.
                val startY = first * window.cellHeight and -2
                if (stripFirst != first) {
                    val reader = checkNotNull(decoder)
                    strip?.recycle()
                    val endY = minOf(reader.height, (first + window.rows) * window.cellHeight)
                    strip = requireNotNull(reader.decodeRegion(Rect(0, startY, reader.width, endY), null))
                    stripFirst = first
                }
                val x = cell % part.columns * window.cellWidth
                val y = row * window.cellHeight - startY
                source.set(x, y, x + window.cellWidth, y + window.cellHeight)
                bitmap.eraseColor(Color.TRANSPARENT)
                canvas.drawBitmap(checkNotNull(strip), source, target, paint)
                lastFrame = index
                return bitmap
            } catch (failure: Exception) {
                throw VideoFrameProcessingException(failure)
            }
        }

        @Synchronized
        override fun close() {
            decoder?.recycle()
            decoder = null
            strip?.recycle()
            strip = null
            active = null
            stripFirst = -1
            lastFrame = -1
        }
    }

    override fun close() {
        sprites.forEach { it.close() }
        pixels.forEach { it.recycle() }
    }
}
