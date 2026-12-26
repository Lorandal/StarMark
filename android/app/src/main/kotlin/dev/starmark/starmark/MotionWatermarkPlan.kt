package dev.starmark.starmark

import java.io.File

/** Validated, export-scoped sprite tracks in the painter's original draw order. */
internal class MotionWatermarkPlan private constructor(val layers: List<Layer>) {
    sealed interface Layer
    data object Photo : Layer
    data class Plate(val file: File) : Layer
    data class Window(val sample: Int, val rows: Int, val cellWidth: Int, val cellHeight: Int)
    data class Part(val file: File, val first: Int, val count: Int, val columns: Int) {
        val rows get() = (count + columns - 1) / columns

        // Downsample only on whole cell boundaries, never below the drawn size.
        // A region decode of lossless WebP can still decompress preceding scanlines:
        // prefer a single decode per part, falling back to bounded full-width strips.
        fun window(w: Int, h: Int, targetWidth: Int, targetHeight: Int, pixelLimit: Int): Window {
            require(w in 1..8192 && h in 1..8192 && w * h <= 32_000_000)
            require(w % columns == 0 && h % rows == 0)
            val cw = w / columns
            val ch = h / rows
            var sample = 1
            while (cw % (2 * sample) == 0 && ch % (2 * sample) == 0 &&
                cw / (2 * sample) >= targetWidth && ch / (2 * sample) >= targetHeight) sample *= 2
            if ((w / sample) * (h / sample) <= pixelLimit) return Window(sample, rows, cw / sample, ch / sample)
            // Crop in original pixel coordinates. Allow for an extra line at odd WebP origins.
            val stripRows = (pixelLimit / w - (ch and 1)) / ch
            require(stripRows > 0)
            return Window(1, stripRows, cw, ch)
        }
    }
    data class Track(
        val parts: List<Part>,
        val frames: Int,
        val x: Float, val y: Float, val width: Float, val height: Float,
        val opacity: Float,
        val mode: String,
        val durationUs: Long,
        val fitLive: Boolean,
    ) : Layer {
        /** Media3 may request the same timestamp twice on HDR, or skip source frames. */
        fun frameAt(timeUs: Long, liveDurationUs: Long): Int {
            val duration = if (fitLive) liveDurationUs else durationUs
            require(duration in 1..3_600_000_000L)
            val t = timeUs.coerceAtLeast(0L)
            if (mode == "once" && t >= duration) return frames - 1
            if (mode == "pingPong") {
                val span = 2 * (frames - 1)
                val step = ((t % duration) * span / duration).toInt()
                return minOf(step, span - step)
            }
            return ((t % duration) * frames / duration).toInt()
        }
    }

    companion object {
        private val filename = Regex("[A-Za-z0-9_-][A-Za-z0-9._-]{0,119}\\.(png|webp)")

        fun parse(data: Any, input: File): MotionWatermarkPlan {
            val expected = File(input.canonicalFile.parentFile, input.name + ".motion")
            require(expected.isDirectory && expected.canonicalFile == expected)
            fun resource(value: Any?): File {
                require(value is String && filename.matches(value))
                val file = File(expected, value)
                require(file.isFile && file.canonicalFile == file && file.length() in 1..32L * 1024 * 1024)
                return file
            }
            fun integer(value: Any?, range: IntRange): Int {
                require(value is Number && value.toInt() in range && value.toDouble() == value.toInt().toDouble())
                return value.toInt()
            }
            fun scalar(value: Any?): Float {
                require(value is Number && value.toFloat().isFinite())
                return value.toFloat()
            }
            val raw = (data as? Map<*, *>)?.get("layers")
            // The HDR overlay shader uses two texture samplers per layer, plus the video.
            require(raw is List<*> && raw.size in 2..8)
            val layers = raw.map { item ->
                require(item is Map<*, *>)
                val records = item["parts"]
                if (item["photo"] == true) {
                    require(records == null && item["file"] == null)
                    return@map Photo
                }
                if (records == null) return@map Plate(resource(item["file"]))
                require(item["file"] == null && records is List<*> && records.size in 1..64)
                val frames = integer(item["frames"], 2..1024)
                var cursor = 0
                val parts = records.map { part ->
                    require(part is Map<*, *>)
                    val first = integer(part["first"], 0 until frames)
                    val count = integer(part["count"], 1..frames)
                    require(first == cursor && cursor + count <= frames)
                    cursor += count
                    Part(resource(part["file"]), first, count, integer(part["columns"], 1..128))
                }
                require(cursor == frames)
                val rect = item["rect"]
                require(rect is List<*> && rect.size == 4)
                val (x, y, width, height) = rect.map(::scalar)
                require(width > 0 && height > 0 && width <= 16 && height <= 16)
                require(x < 1 && y < 1 && x + width > 0 && y + height > 0)
                val opacity = scalar(item["opacity"] ?: 1)
                require(opacity in 0f..1f)
                val mode = item["mode"] ?: "loop"
                val fit = item["fit"] ?: "live"
                require(mode is String && mode in setOf("loop", "once", "pingPong"))
                require(fit == "live" || fit == "fixed")
                val durationMs = integer(item["durationMs"] ?: 3000, 1..3_600_000)
                Track(parts, frames, x, y, width, height, opacity, mode, durationMs * 1000L, fit == "live")
            }
            require(layers.count { it === Photo } == 1 && layers.count { it is Track } in 1..4)
            return MotionWatermarkPlan(layers)
        }
    }
}
