package dev.starmark.starmark

import android.graphics.Bitmap
import android.graphics.ColorSpace
import java.io.ByteArrayOutputStream

/** The tiled and single-bitmap encoders return the same cover metadata. */
internal data class EncodedPhoto(
    val width: Int,
    val height: Int,
    val isSrgb: Boolean,
    val hdr: PhotoHdr.Attachment?,
)

/** Shared JPEG parameters. Restoration may need an ICC profile without running an export. */
internal object PhotoJpeg {
    fun quality(args: Map<*, *>) = (args["quality"] as? Number)?.toInt()?.coerceIn(1, 100) ?: 100

    /** Let Android describe its exact bitmap colour space; no hand-written ICC matrices. */
    internal fun iccProfile(space: ColorSpace): ByteArray? {
        val bitmap = Bitmap.createBitmap(1,1,Bitmap.Config.ARGB_8888,false,space)
        val bytes = try { ByteArrayOutputStream().also { check(bitmap.compress(Bitmap.CompressFormat.JPEG,100,it)) }.toByteArray() }
            finally { bitmap.recycle() }
        var p=2; val parts = sortedMapOf<Int,ByteArray>(); var count=0
        val signature="ICC_PROFILE\u0000".toByteArray(Charsets.US_ASCII)
        while (p+4 <= bytes.size && bytes[p]==0xff.toByte()) {
            val marker=bytes[p+1].toInt() and 255
            if (marker==0xda || marker==0xd9) break
            val length=((bytes[p+2].toInt() and 255) shl 8) or (bytes[p+3].toInt() and 255)
            require(length>=2 && p+2+length<=bytes.size)
            if (marker==0xe2 && length>=16 && signature.indices.all { bytes[p+4+it]==signature[it] }) {
                val number=bytes[p+16].toInt() and 255; count=bytes[p+17].toInt() and 255
                require(number in 1..count && !parts.containsKey(number))
                parts[number]=bytes.copyOfRange(p+18,p+2+length)
            }
            p+=length+2
        }
        if (parts.isEmpty()) { check(space.isSrgb) { "无法保存原片 ICC 色彩配置" }; return null }
        check(parts.size==count && parts.keys.toList()==(1..count).toList())
        return ByteArrayOutputStream().also { out -> parts.values.forEach { out.write(it) } }.toByteArray()
    }
}
