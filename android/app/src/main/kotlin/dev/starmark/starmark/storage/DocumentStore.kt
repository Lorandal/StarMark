package dev.starmark.starmark.storage

import android.content.ContentResolver
import android.net.Uri
import android.os.StatFs
import android.provider.OpenableColumns
import dev.starmark.starmark.copyWatermarkZip
import java.io.File
import java.util.UUID

/** Shared by the system picker and the share sheet, confined to the serial I/O queue. */
internal class DocumentStore(private val contentResolver: ContentResolver, private val files: PrivateFiles) {
    private val baseDir get() = files.baseDir
    private val pickedZipCopies = mutableSetOf<String>()

    fun availableBytes() = StatFs(baseDir.path).availableBytes

    fun releasePickedZip(path: String?): Boolean =
        path != null && pickedZipCopies.remove(path) && files.resolve(path).delete()

    fun saveZip(path: String, uri: Uri): String {
        val file = files.resolve(path)
        contentResolver.openOutputStream(uri)?.use { output ->
            file.inputStream().use { it.copyTo(output) }
        } ?: error("无法写入目标文件")
        return uri.toString()
    }

    fun readPickedResource(uri: Uri, defaultTitle: String, useProviderTitle: Boolean = true): Map<String, Any> {
        var title = defaultTitle
        val maxBytes = 32 * 1024 * 1024
        val metadata = runCatching {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (useProviderTitle && nameIndex >= 0) title = cursor.getString(nameIndex) ?: title
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) cursor.getLong(sizeIndex) else null
            }
        }.getOrNull()
        require(metadata == null || metadata <= maxBytes) { "资源超过 32 MiB" }
        val bytes = contentResolver.openInputStream(uri)?.use { input ->
            java.io.ByteArrayOutputStream().use { output ->
                val buffer = ByteArray(8192)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    require(output.size() + count <= maxBytes) { "资源超过 32 MiB" }
                    output.write(buffer, 0, count)
                }
                output.toByteArray()
            }
        } ?: error("无法读取资源文件")
        return mapOf("title" to title, "bytes" to bytes)
    }

    fun readPickedZip(uri: Uri): String {
        val file = File(baseDir, "import-${UUID.randomUUID()}.zip")
        val declaredSize = runCatching {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                val column = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (cursor.moveToFirst() && column >= 0 && !cursor.isNull(column)) cursor.getLong(column) else null
            }
        }.getOrNull()
        try {
            contentResolver.openInputStream(uri)?.use { input ->
                copyWatermarkZip(input, { file.outputStream() }, declaredSize, ::availableBytes)
            } ?: error("无法读取样式包")
            pickedZipCopies.add(file.absolutePath)
            return file.absolutePath
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }
}
