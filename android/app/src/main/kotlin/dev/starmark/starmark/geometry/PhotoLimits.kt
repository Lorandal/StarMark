package dev.starmark.starmark.geometry

/** One budget for input validation, output allocation and the editor's size controls. */
internal object PhotoLimits {
    const val BITMAP_PIXELS = 32_000_000L
    const val SOURCE_PIXELS = 210_000_000L
    const val MAX_PIXELS = 520_000_000L
    const val MAX_EDGE = 32768

    fun validSize(width: Int, height: Int) = width in 1..MAX_EDGE && height in 1..MAX_EDGE &&
        width.toLong() * height <= MAX_PIXELS
}
