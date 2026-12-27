package dev.starmark.starmark

import java.io.File

/** Work only on the app's imported copy; never mutate the picked MediaStore original. */
internal object PhotoImportPreparation {
    data class Prepared(val source: File, val documentJson: String?, val factoryRestored: Boolean)

    fun prepare(source: File, autoRemove: Boolean, context: android.content.Context? = null): Prepared {
        var current = source
        var document: String? = null
        val recovered = File(source.parentFile, "unmarked-original.img")
        val restored = PhotoContainers.restoreOriginal(current, recovered)
        if (restored != null) {
            current = recovered
            document = restored.documentJson
            source.delete() // Just our temporary imported copy, now superseded by its original.
        }
        var factoryRestored = false
        if (autoRemove) {
            val destination = File(source.parentFile, "factory-restored.img")
            val result = XiaomiWatermarkRecovery.recover(current, destination, context)
            if (result != null) {
                current.delete()
                current = result.file
                factoryRestored = true
            }
        }
        return Prepared(current, document, factoryRestored)
    }
}
