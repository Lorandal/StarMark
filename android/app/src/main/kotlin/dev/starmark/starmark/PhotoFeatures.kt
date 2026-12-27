package dev.starmark.starmark

import android.graphics.BitmapFactory
import java.io.File

/** Read-only inspection. Neither export nor metadata probing should enter import/recovery. */
internal data class PhotoFeatures(
    val hdr: Boolean?,
    val hdrStatus: String,
    val hdrPossible: Boolean,
    val live: Boolean,
    val reversible: Boolean,
    val sourceHasAlpha: Boolean,
) {
    private val hdrUncertain get() = hdr == null && hdrPossible
    val allowsPrivateCopy get() = !live && hdr != true && !hdrUncertain

    fun asMap(): Map<String, Any?> = mapOf(
        "hdr" to hdr, "hdrStatus" to hdrStatus, "hdrUncertain" to hdrUncertain,
        "hdrPossible" to hdrPossible, "live" to live, "reversible" to reversible,
        "sourceHasAlpha" to sourceHasAlpha,
    )

    companion object {
        fun inspect(source: File): PhotoFeatures {
            val hdr = PhotoHdr.inspect(source)
            val container = PhotoContainers.inspect(source)
            return PhotoFeatures(
                hdr.hasGainmap, hdr.status, hdr.mayContainGainmap,
                live = container.motion != null,
                reversible = container.reversible != null,
                sourceHasAlpha = sourceHasAlpha(source),
            )
        }

        private fun sourceHasAlpha(source: File): Boolean {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(source.path, options)
            if (options.outMimeType == "image/jpeg") return false
            options.inJustDecodeBounds = false
            options.inSampleSize = 1
            while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 64) options.inSampleSize *= 2
            val probe = BitmapFactory.decodeFile(source.path, options) ?: return false
            return try { probe.hasAlpha() } finally { probe.recycle() }
        }
    }
}
