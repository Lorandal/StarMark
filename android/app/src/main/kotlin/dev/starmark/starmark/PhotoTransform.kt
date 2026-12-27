package dev.starmark.starmark

import android.graphics.Matrix
import android.graphics.Rect

/** Source, upright and preview coordinates must agree across SDR, gainmap and tiled paths. */
internal object PhotoTransform {
    /** Largest decoder sample that still supplies every requested upright pixel. */
    fun sourceSampleSize(rawWidth: Int, rawHeight: Int, rect: Rect, orientation: Int): Int {
        val rotated = orientation in 5..8
        val wantedWidth = if (rotated) rect.height() else rect.width()
        val wantedHeight = if (rotated) rect.width() else rect.height()
        require(wantedWidth > 0 && wantedHeight > 0)
        var sample = 1
        while (rawWidth / (2 * sample) >= wantedWidth && rawHeight / (2 * sample) >= wantedHeight) sample *= 2
        return sample
    }

    fun scaledRect(rect: Rect, width: Int, height: Int, targetWidth: Int, targetHeight: Int): Rect {
        fun edge(value: Int, target: Int, original: Int) = ((value.toLong() * target + original / 2) / original).toInt()
        val left = edge(rect.left, targetWidth, width).coerceIn(0, targetWidth - 1)
        val top = edge(rect.top, targetHeight, height).coerceIn(0, targetHeight - 1)
        return Rect(left, top,
            edge(rect.right, targetWidth, width).coerceIn(left + 1, targetWidth),
            edge(rect.bottom, targetHeight, height).coerceIn(top + 1, targetHeight))
    }

    /** EXIF inverse transform in normalized coordinates. The caller reuses its scratch pair per pixel. */
    internal fun toRaw(u: Double, v: Double, orientation: Int, result: DoubleArray) {
        result[0] = when (orientation) { 2, 3 -> 1 - u; 5, 6 -> v; 7, 8 -> 1 - v; else -> u }
        result[1] = when (orientation) { 3, 4 -> 1 - v; 5, 8 -> u; 6, 7 -> 1 - u; else -> v }
    }

    fun sourceMatrix(width: Int, height: Int, rect: Rect, orientation: Int): Matrix {
        val src = FloatArray(6)
        val dst = floatArrayOf(rect.left.toFloat(), rect.top.toFloat(),
            rect.right.toFloat(), rect.top.toFloat(), rect.left.toFloat(), rect.bottom.toFloat())
        val raw = DoubleArray(2)
        for (i in 0..2) {
            toRaw(if (i == 1) 1.0 else 0.0, if (i == 2) 1.0 else 0.0,
                if (orientation == 0) 1 else orientation, raw)
            src[2*i] = (raw[0] * width).toFloat()
            src[2*i+1] = (raw[1] * height).toFloat()
        }
        return Matrix().apply { check(setPolyToPoly(src, 0, dst, 0, 3)) }
    }
}
