package dev.starmark.starmark.storage

import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.text.TextRunShaper
import android.os.Build
import android.system.Os
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.io.File
import java.security.MessageDigest

/** A missing download is an ordinary, ready-to-draw system font. Only initial loading is null. */
internal object StarFontStore {
    private const val fileName = "MiSansVF.ttf"
    // Pin the same edition as lib/infrastructure/resources/resource_downloader.dart.
    private const val fileSize = 20_093_424L
    const val fingerprint = "0ddef90648998900175cfdca9a6f087a2544c182f130b0ad4f7e94a03a115e79"
    data class State(val downloaded: Typeface?, val systemMiSans: Boolean)
    private data class Stamp(val inode: Long, val length: Long, val modified: Long)
    private var stamp: Stamp? = null
    private val state = MutableStateFlow<State?>(null)
    val current = state.asStateFlow()

    // Called on IO from both the theme and the resource manager after an atomic install/removal.
    @Synchronized
    fun refresh(filesDir: File): State {
        val downloaded = runCatching {
            val file = File(filesDir.canonicalFile, "starmark/resources/StarFont/$fileName")
            if (!file.isFile || file.canonicalFile != file) return@runCatching null
            val metadata = Os.stat(file.path)
            require(metadata.st_size == fileSize)
            val version = Stamp(metadata.st_ino, metadata.st_size, metadata.st_mtime)
            if (version == stamp) state.value?.downloaded?.let { return@runCatching it }
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { stream ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = stream.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            require(digest.digest().joinToString("") { "%02x".format(it) } == fingerprint)
            requireNotNull(Typeface.Builder(file).build()).also { stamp = version }
        }.getOrNull()
        if (downloaded == null) stamp = null
        return State(downloaded, systemUsesMiSans()).also { state.value = it }
    }

    fun status(filesDir: File): Map<String, Any> = refresh(filesDir).let {
        mapOf("systemMiSans" to it.systemMiSans, "downloaded" to (it.downloaded != null), "fileName" to fileName)
    }

    /** Probe what the system actually renders. An installed font or a device brand is insufficient. */
    private fun systemUsesMiSans(): Boolean = runCatching {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.DEFAULT; textSize = 32f }
        val text = "星拓Mi1"
        val glyphs = TextRunShaper.shapeTextRun(text, 0, text.length, 0, text.length, 0f, 0f, false, paint)
        val seen = mutableSetOf<Pair<Int, Int>>()
        var known = false
        for (index in 0 until glyphs.glyphCount()) {
            if (glyphs.getGlyphId(index) == 0) continue
            val font = glyphs.getFont(index)
            if (!seen.add(font.sourceIdentifier to font.ttcIndex)) continue
            val matches = runCatching { miSansInFont(font.buffer, font.ttcIndex) }.getOrNull()
                ?: font.file?.nameWithoutExtension?.let(::isMiSansFamily) ?: continue
            if (matches) return@runCatching true
            known = true
        }
        if (known) false else null
    }.getOrNull() ?: runCatching {
        Build.VERSION.SDK_INT >= 34 && isMiSansFamily(Typeface.DEFAULT.systemFontFamilyName)
    }.getOrDefault(false)
}
