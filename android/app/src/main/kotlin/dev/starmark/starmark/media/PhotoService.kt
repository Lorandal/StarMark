package dev.starmark.starmark.media

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.exifinterface.media.ExifInterface
import dev.starmark.starmark.PhotoExporter
import dev.starmark.starmark.PhotoExportSizeProbe
import dev.starmark.starmark.PhotoFeatures
import dev.starmark.starmark.PhotoImportPreparation
import dev.starmark.starmark.copyPhotoSource
import dev.starmark.starmark.shouldReadOriginalPhoto
import dev.starmark.starmark.storage.PrivateFiles
import java.io.File
import java.util.UUID
import kotlin.math.max

/** Blocking photo operations. The caller supplies the thread and progress transport. */
internal class PhotoService(
    private val context: Context,
    private val files: PrivateFiles,
    private val progress: (String) -> Unit,
) {
    private val contentResolver get() = context.contentResolver
    private val baseDir get() = files.baseDir

    fun metadata(path: String): Map<String, Any?> {
        val source = files.resolve(path)
        require(source.isFile) { "原始照片不存在" }
        return photoMetadata(ExifInterface(source))
    }

    fun features(path: String) = PhotoFeatures.inspect(files.resolve(path)).asMap()

    fun exportSizeProbe(path: String, levels: List<*>) =
        PhotoExportSizeProbe.measure(files.resolve(path), levels)

    fun saveJpeg(args: Map<*, *>): Map<String, Any?> {
        val input = files.resolve(args["path"] as String)
        val source = (args["sourcePath"] as? String)?.let(files::resolve)
        return PhotoExporter.save(context, input, source, args)
    }

    fun importPhoto(uri: Uri, autoRemove: Boolean = false): Map<String, Any?> {
        progress("reading")
        val originalName = runCatching {
            contentResolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use { cursor ->
                val column=cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if(column>=0 && cursor.moveToFirst()) cursor.getString(column) else null
            }
        }.getOrNull()?.takeIf { it.isNotBlank() }
            ?: if(uri.scheme=="file") uri.lastPathSegment else null
        val folder=File(baseDir,"assets/${UUID.randomUUID()}").apply { mkdirs() }
        try {
            var source=File(folder,"source.img")
            val originalAllowed = shouldReadOriginalPhoto(uri.scheme, uri.authority,
                context.checkSelfPermission(android.Manifest.permission.ACCESS_MEDIA_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED)
            copyPhotoSource(source,
                original = if (originalAllowed) ({ contentResolver.openInputStream(MediaStore.setRequireOriginal(uri)) }) else null,
                regular = { contentResolver.openInputStream(uri) })
            // A Gallery URI may label a JPEG Live photo as a generic file,
            // image/jpg, video, or no MIME at all. Validate the copied cover's
            // actual codec, never discard its video trailer or trust the label.
            val importedBounds = checkedPhotoBounds(source)
            val prepared = PhotoImportPreparation.prepare(source, autoRemove, context)
            progress("preparing")
            val bounds = if (source == prepared.source) importedBounds else checkedPhotoBounds(prepared.source)
            source = prepared.source
            val exif=ExifInterface(source)
            val orientation=exif.getAttributeInt(ExifInterface.TAG_ORIENTATION,ExifInterface.ORIENTATION_NORMAL)
                .let { if (it == ExifInterface.ORIENTATION_UNDEFINED) ExifInterface.ORIENTATION_NORMAL else it }
            val swapped=orientation in 5..8
            val preview=decodeOriented(source,orientation,2048)
            val previewFile=File(folder,"preview.png")
            try { previewFile.outputStream().use { check(preview.compress(Bitmap.CompressFormat.PNG,100,it)) { "照片预览保存失败" } } }
            finally { preview.recycle() }
            return mapOf("id" to folder.name,"path" to source.path,"preview" to previewFile.path,"width" to if(swapped)bounds.outHeight else bounds.outWidth,"height" to if(swapped)bounds.outWidth else bounds.outHeight,"orientation" to orientation,
                "metadata" to photoMetadata(exif),
                "originalName" to originalName,
                "restoredDocument" to prepared.documentJson?.let { org.json.JSONObject(it).toString() },
                "factoryRestored" to prepared.factoryRestored) + PhotoFeatures.inspect(source).asMap()
        }catch(e:Exception){folder.deleteRecursively();throw e}
        catch(e:OutOfMemoryError){folder.deleteRecursively();throw e}
    }
    private fun checkedPhotoBounds(source: File): BitmapFactory.Options {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.path, bounds)
        require(bounds.outMimeType in setOf("image/jpeg", "image/png", "image/heic", "image/heif")) {
            "请选择 JPEG、PNG 或 HEIF 照片"
        }
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "照片无法解码" }
        return bounds
    }
    private fun photoMetadata(exif: ExifInterface): Map<String, Any?> {
        fun number(tag: String) = exif.getAttributeDouble(tag, 0.0)
            .takeIf { it.isFinite() && it > 0 } ?: 0.0
        return mapOf(
            "make" to (exif.getAttribute(ExifInterface.TAG_MAKE) ?: ""),
            "model" to (exif.getAttribute(ExifInterface.TAG_MODEL) ?: ""),
            "iso" to number(ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY),
            "aperture" to number(ExifInterface.TAG_F_NUMBER),
            "focal" to number(ExifInterface.TAG_FOCAL_LENGTH),
            "focal35mm" to number(ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM),
            "exposure" to number(ExifInterface.TAG_EXPOSURE_TIME),
            "dateTime" to (exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
                ?: exif.getAttribute(ExifInterface.TAG_DATETIME) ?: ""),
            "latitude" to exif.latLong?.get(0),
            "longitude" to exif.latLong?.get(1),
        )
    }
}

internal fun decodeOriented(source:File,orientation:Int,maxEdge:Int):Bitmap {
    val bounds=BitmapFactory.Options().apply { inJustDecodeBounds=true };BitmapFactory.decodeFile(source.path,bounds)
    var sample=1
    while(max(bounds.outWidth,bounds.outHeight)/sample>maxEdge*2)sample*=2
    val bitmap=BitmapFactory.decodeFile(source.path,BitmapFactory.Options().apply {inSampleSize=sample;inPreferredConfig=Bitmap.Config.ARGB_8888})?:error("照片解码失败")
    val matrix=Matrix().apply { when(orientation){2->setScale(-1f,1f);3->setRotate(180f);4->setScale(1f,-1f);5->{setRotate(90f);postScale(-1f,1f)};6->setRotate(90f);7->{setRotate(-90f);postScale(-1f,1f)};8->setRotate(-90f)} }
    // Combine orientation and preview scaling: never allocate a second full sampled image.
    val scale=minOf(1f,maxEdge.toFloat()/max(bitmap.width,bitmap.height))
    matrix.postScale(scale,scale)
    return try {
        val output=Bitmap.createBitmap(bitmap,0,0,bitmap.width,bitmap.height,matrix,true)
        if(output!==bitmap)bitmap.recycle()
        output
    } catch(error:Throwable) { bitmap.recycle();throw error }
}
