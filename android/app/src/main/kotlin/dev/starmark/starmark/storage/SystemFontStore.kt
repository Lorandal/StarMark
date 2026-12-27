package dev.starmark.starmark.storage

import android.graphics.fonts.Font
import android.graphics.fonts.SystemFonts
import java.io.File
import java.security.MessageDigest

/** Resolves opaque engine IDs to the fonts enumerated on this device. */
internal class SystemFontStore(files: PrivateFiles) {
    private val baseDir = files.baseDir
    private val fontFiles = mutableMapOf<String, Font>()

    fun listFonts():List<Map<String,Any?>> {
        fontFiles.clear()
        return SystemFonts.getAvailableFonts().filter{it.ttcIndex==0}.sortedBy{it.file?.name?:""}.mapNotNull { font->
            val file=font.file?:return@mapNotNull null
            if(!file.canRead())return@mapNotNull null
            val axes=font.axes?.associate{it.tag to it.styleValue.toDouble()}?:emptyMap()
            val axisKey=axes.entries.sortedBy{it.key}.joinToString("-"){"${it.key}${it.value}"}
            val id="sys-${file.name}-${font.style.weight}-${font.style.slant}-${font.ttcIndex}-$axisKey"
            fontFiles[id]=font
            mapOf("id" to id,"title" to file.nameWithoutExtension,"weight" to font.style.weight,"style" to if(font.style.slant==1)"italic" else "normal","axes" to axes,"source" to "system","fingerprint" to "${file.length()}-${file.lastModified()}")
        }.distinctBy{it["id"]}.take(150)
    }
    fun prepareFont(id:String):Map<String,String> {
        if(fontFiles[id]==null)listFonts()
        val font=fontFiles[id]?:error("系统字体不可用，请重新选择")
        val bytes=font.buffer.duplicate().apply{rewind()}.let { b->ByteArray(b.remaining()).also{b.get(it)} }
        val digest=MessageDigest.getInstance("SHA-256").digest(bytes).joinToString(""){"%02x".format(it)}
        val dir=File(baseDir,"fonts").apply{mkdirs()};val file=File(dir,"$digest.font")
        if(!file.exists())file.writeBytes(bytes)
        return mapOf("path" to file.path,"fingerprint" to digest,"family" to "System_$digest")
    }
}
