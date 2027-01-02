package dev.starmark.starmark.bridge

import android.content.Context
import android.content.Intent
import android.os.Build
import dev.starmark.starmark.IncomingShares
import dev.starmark.starmark.LivePreviewPlayer
import dev.starmark.starmark.UpdateDownloads
import dev.starmark.starmark.media.PhotoEffects
import dev.starmark.starmark.media.PhotoService
import dev.starmark.starmark.storage.DocumentStore
import dev.starmark.starmark.storage.PrivateFiles
import dev.starmark.starmark.storage.StarFontStore
import dev.starmark.starmark.storage.SystemFontStore
import dev.starmark.starmark.updates.installedAppUpdateInfo
import dev.starmark.starmark.xiaomi.XiaomiFilterBlur
import dev.starmark.starmark.xiaomiLunarDate
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File

/** One adapter per engine. No activity, lifecycle owner or Compose state is needed by the services. */
internal class NativeServicesChannel(
    private val app: Context,
    messenger: BinaryMessenger,
    textures: TextureRegistry,
    private val shares: IncomingShares,
    photoIntent: (Boolean) -> Intent,
    launch: (Intent) -> Unit,
    importProgress: (String) -> Unit,
) : MethodChannel.MethodCallHandler, AutoCloseable {
    private val channel = MethodChannel(messenger, "dev.starmark/native")
    private var closed = false
    private val files = PrivateFiles(File(app.filesDir, "starmark"))
    private val documents = DocumentStore(app.contentResolver, files)
    private val fonts = SystemFontStore(files)
    private val effects = PhotoEffects(files, XiaomiFilterBlur::process)
    val work = NativeWorkQueue(app.mainExecutor)
    val photos = PhotoService(app, files) { phase ->
        app.mainExecutor.execute { if (!closed) importProgress(phase) }
    }
    val picker = DocumentPicker(files, documents, photos, work, photoIntent, launch)
    private val preview = LivePreviewPlayer(
        allocateTexture = {
            val entry = textures.createSurfaceTexture()
            LivePreviewPlayer.Texture(entry.id(), entry.surfaceTexture(), entry::release)
        },
        executor = work.executor,
        privateFile = files::resolve,
    )

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (closed) return result.error("cancelled", "编辑器已关闭", null)
        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
        when (val method = call.method) {
            "motion.open", "motion.control", "motion.position", "motion.close" ->
                preview.handle(method, args, result::success)
            "share.next", "share.read", "share.finish" -> share(method, args, result)
            "pickPhotos", "pickZip", "pickFont", "pickRegionImage", "saveZip" -> picker.open(method, args, result)
            "app.updateInfo" -> work.background(result) { installedAppUpdateInfo(app) }
            "app.openUpdate" -> startUpdate(args, result)
            "capabilities" -> result.success(mapOf(
                "api" to Build.VERSION.SDK_INT, "imageBlur" to true, "manufacturer" to Build.MANUFACTURER,
            ))
            "directory" -> result.success(files.baseDir.absolutePath)
            "storage.availableBytes" -> work.background(result) { documents.availableBytes() }
            "releasePickedZip" -> work.background(result) { documents.releasePickedZip(args["path"] as? String) }
            "saveJpeg" -> work.background(result) { photos.saveJpeg(args) }
            "photo.metadata" -> work.background(result) { photos.metadata(args["path"] as String) }
            "photo.features" -> work.background(result) { photos.features(args["path"] as String) }
            "photo.exportSizeProbe" -> work.background(result) {
                photos.exportSizeProbe(args["path"] as String, args["qualityLevels"] as List<*>)
            }
            "blur" -> work.background(result) { effects.blur(args) }
            "xiaomi.blur", "xiaomi.glass" -> work.background(result) { effects.xiaomiBlur(args, glass = method == "xiaomi.glass") }
            "date.lunar" -> work.background(result) {
                xiaomiLunarDate((args["year"] as Number).toInt(), (args["month"] as Number).toInt(), (args["day"] as Number).toInt())
            }
            "fonts" -> work.background(result) { fonts.listFonts() }
            "fonts.status" -> work.background(result) { StarFontStore.status(app.filesDir) }
            "prepareFont" -> work.background(result) { fonts.prepareFont(args["id"] as String) }
            else -> result.notImplemented()
        }
    }

    private fun startUpdate(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            UpdateDownloads.start(app, args["url"] as String, args["versionName"] as String)
        } catch (_: Exception) {
            return result.error("update_download", "无法开始下载，请重新检查更新", null)
        }
        result.success(null)
    }

    private fun share(method: String, args: Map<*, *>, result: MethodChannel.Result) {
        // Snapshot the queue head on the main thread. Worker copies must keep the original batch ID.
        val batch = shares.first
        when (method) {
            "share.finish" -> result.success(shares.finish(args["id"] as? String))
            "share.next" -> if (batch == null) result.success(null) else work.background(result) { shares.describe(batch) }
            "share.read" -> work.background(result) {
                val use = args["as"] as? String ?: error("缺少导入用途")
                val file = shares.attachment(batch, args["id"] as? String, args["index"] as? Int, use)
                when (use) {
                    "photo" -> photos.importPhoto(file.uri, args["autoRemoveWatermark"] == true)
                    "zip" -> documents.readPickedZip(file.uri)
                    else -> documents.readPickedResource(file.uri, file.title, useProviderTitle = false)
                }
            }
        }
    }

    fun pause() = preview.pause()

    override fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        picker.cancel()
        preview.dispose()
        work.close()
    }
}
