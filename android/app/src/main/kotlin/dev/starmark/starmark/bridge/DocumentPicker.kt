package dev.starmark.starmark.bridge

import android.app.Activity
import android.content.Intent
import android.net.Uri
import dev.starmark.starmark.media.PhotoService
import dev.starmark.starmark.storage.DocumentStore
import dev.starmark.starmark.storage.PrivateFiles
import io.flutter.plugin.common.MethodChannel

internal fun archiveName(suggested: String?, now: Long = System.currentTimeMillis()): String =
    suggested?.takeIf {
        it.length <= 200 && it.endsWith(".zip") && it.none { c -> c == '/' || c == '\\' || c.code < 32 }
    } ?: "StarMark-$now.zip"

/** One outstanding selection. Request parameters cannot be changed by a second call while the UI is open. */
internal class DocumentPicker(
    private val files: PrivateFiles,
    private val documents: DocumentStore,
    private val photos: PhotoService,
    private val queue: NativeWorkQueue,
    private val photoIntent: (Boolean) -> Intent,
    private val launch: (Intent) -> Unit,
) {
    private data class Request(
        val method: String,
        val removeWatermark: Boolean,
        val outputPath: String?,
        val reply: MethodChannel.Result,
    )

    private var pending: Request? = null
    val hasPending get() = pending != null

    fun open(method: String, args: Map<*, *>, reply: MethodChannel.Result) {
        if (hasPending) return reply.error("busy", if (method == "saveZip") "文件操作进行中" else "选择器已打开", null)
        val multiple = args["multiple"] == true
        val output = if (method == "saveZip") args["path"] as? String else null
        try {
            val intent = when (method) {
                "pickPhotos" -> photoIntent(multiple)
                "saveZip" -> {
                    if (output == null || !files.resolve(output).isFile) return reply.error("file", "样式文件不存在", null)
                    Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        type = "application/zip"
                        addCategory(Intent.CATEGORY_OPENABLE)
                        putExtra(Intent.EXTRA_TITLE, archiveName(args["suggestedName"] as? String))
                    }
                }
                else -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    // Providers disagree on font and SVG MIME types. The importer validates the bytes.
                    type = if (method == "pickZip") "application/zip" else "*/*"
                    if (method == "pickFont") putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(
                        "font/ttf", "font/otf", "font/sfnt", "application/x-font-ttf",
                        "application/x-font-opentype", "application/vnd.ms-opentype", "application/octet-stream",
                    ))
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            pending = Request(method, args["autoRemoveWatermark"] == true, output, reply)
            launch(intent)
        } catch (e: Exception) {
            pending = null
            reply.error("picker", e.message, null)
        }
    }

    fun onResult(resultCode: Int, data: Intent?) {
        val request = pending ?: return
        pending = null
        val reply = request.reply
        if (resultCode != Activity.RESULT_OK || data == null) return reply.success(null)
        val output = request.outputPath
        if (output != null) {
            val uri = data.data ?: return reply.success(null)
            return queue.background(reply) { documents.saveZip(output, uri) }
        }
        val uris = buildList<Uri> {
            data.clipData?.let { clip ->
                for (i in 0 until minOf(30, clip.itemCount)) clip.getItemAt(i).uri?.let(::add)
            }
            if (isEmpty()) data.data?.let(::add)
        }
        queue.background(reply) {
            val first = uris.firstOrNull() ?: error("无法读取资源文件")
            when (request.method) {
                "pickFont" -> documents.readPickedResource(first, "导入字体")
                "pickRegionImage" -> documents.readPickedResource(first, "导入图片")
                "pickZip" -> documents.readPickedZip(first)
                else -> uris.map { photos.importPhoto(it, request.removeWatermark) }
            }
        }
    }

    fun cancel() {
        val request = pending ?: return
        pending = null
        request.reply.error("cancelled", "编辑器已关闭", null)
    }
}
