package dev.starmark.starmark.ui

/** Android ARGB byte order. A six-digit edit changes the colour, not its opacity. */
internal fun parseColorHex(input: String, previousArgb: Int): Int? {
    val digits = input.trim().removePrefix("#")
    if (digits.length != 6 && digits.length != 8) return null
    if (digits.any { it !in '0'..'9' && it !in 'A'..'F' && it !in 'a'..'f' }) return null
    val value = digits.toLong(16).toInt()
    return if (digits.length == 6) (previousArgb and 0xff000000.toInt()) or value else value
}

internal fun formatColorHex(argb: Int): String = "#" + argb.toUInt().toString(16).padStart(8, '0').uppercase()
