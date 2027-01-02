package dev.starmark.starmark.storage

import java.nio.ByteBuffer
import java.nio.ByteOrder

internal fun isMiSansFamily(name: String?): Boolean {
    val family = name?.lowercase()?.filter { it.isLetterOrDigit() } ?: return false
    return family.startsWith("misans") || family.startsWith("xiaomisans")
}

/** Read just the selected face's OpenType name records, including faces inside a TTC. */
internal fun miSansInFont(buffer: ByteBuffer, face: Int): Boolean? = runCatching {
    val data = buffer.duplicate().order(ByteOrder.BIG_ENDIAN)
    fun u16(offset: Int) = data.getShort(offset).toInt() and 0xffff
    val base = if (data.getInt(0) == 0x74746366) { // ttcf
        require(face in 0 until data.getInt(8) && face < data.limit() / 4 - 3)
        data.getInt(12 + 4 * face)
    } else {
        require(face == 0)
        0
    }
    require(base in 0..data.limit() - 12)
    val tables = u16(base + 4)
    require(tables in 1..512 && tables <= (data.limit() - base - 12) / 16)
    val record = (0 until tables).firstOrNull { data.getInt(base + 12 + it * 16) == 0x6e616d65 }
        ?: return@runCatching null // name
    val offset = data.getInt(base + 12 + record * 16 + 8)
    val length = data.getInt(base + 12 + record * 16 + 12)
    require(length >= 6 && offset in 0..data.limit() - length)
    val count = u16(offset + 2)
    val strings = u16(offset + 4)
    require(count in 1..4096 && strings in (6 + count * 12)..length)
    var foundName = false
    for (index in 0 until count) {
        val entry = offset + 6 + index * 12
        when (u16(entry + 6)) {
            1, 4, 6, 16 -> Unit // family, full, PostScript, typographic family
            else -> continue
        }
        val charset = when (u16(entry)) {
            0, 3 -> Charsets.UTF_16BE
            1 -> Charsets.ISO_8859_1
            else -> continue
        }
        val size = u16(entry + 8)
        val start = strings + u16(entry + 10)
        if (size !in 1..512 || start > length - size) continue
        val bytes = ByteArray(size)
        data.position(offset + start)
        data.get(bytes)
        foundName = true
        if (isMiSansFamily(String(bytes, charset))) return@runCatching true
    }
    if (foundName) false else null
}.getOrNull()
