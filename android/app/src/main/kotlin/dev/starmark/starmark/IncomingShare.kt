package dev.starmark.starmark

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Process
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.IntentCompat
import java.util.UUID

internal data class SharedAttachment(val uri: Uri, val title: String, val format: SharedFormat, val error: String? = null) {
    fun describe(index: Int) = mapOf(
        "index" to index, "kind" to format.kind, "title" to title, "mime" to format.mime,
        "canUseAsRegion" to format.region, "error" to error,
    )
}

/** Only the main thread mutates the inbox. Describing and copying each batch runs on the
 *  serial import executor; temporary read grants belong to this receiving Activity. */
internal class IncomingShares(private val context: Context) {
    class Batch(
        val id: String, val uris: List<Uri>, val error: String?, val mime: String? = null,
        val grantItems: Set<Uri> = emptySet(),
    ) {
        var attachments: List<SharedAttachment>? = null
    }
    private val pending = ArrayDeque<Batch>()
    val first get() = pending.firstOrNull()

    private val ownAuthorities by lazy {
        context.packageManager.getPackageInfo(
            context.packageName, PackageManager.PackageInfoFlags.of(PackageManager.GET_PROVIDERS.toLong()),
        ).providers.orEmpty().flatMap { it.authority.orEmpty().split(';') }.toSet()
    }

    fun receive(intent: Intent): Boolean {
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return false
        val id = UUID.randomUUID().toString()
        val batch = try {
            val uris = linkedSetOf<Uri>()
            val grantItems = mutableSetOf<Uri>()
            val grantsRead = intent.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0
            if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
                    ?.forEach { uris.add(it) }
            } else {
                IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)?.let(uris::add)
            }
            intent.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uri ->
                    uris.add(uri)
                    if (grantsRead) grantItems.add(uri)
                }
            }
            if (grantsRead) intent.data?.let(grantItems::add)
            if (uris.isEmpty()) intent.data?.let(uris::add)
            when {
                uris.isEmpty() -> Batch(id, emptyList(), "分享中没有可导入的文件")
                uris.size > 30 -> Batch(id, emptyList(), "每次最多分享 30 个文件")
                else -> Batch(id, uris.toList(), null, intent.type, grantItems)
            }
        } catch (_: RuntimeException) {
            Batch(id, emptyList(), "无法读取这次分享的附件")
        }
        pending.addLast(batch)
        return true
    }

    fun finish(id: String?): Boolean {
        if (first?.id != id || id == null) return false
        pending.removeFirst()
        return true
    }

    fun save(state: Bundle) {
        val batches = pending.map { batch ->
            Bundle().apply {
                putString("id", batch.id)
                putString("error", batch.error)
                putString("mime", batch.mime)
                putStringArrayList("uris", ArrayList(batch.uris.map(Uri::toString)))
                putIntArray("grantItems", batch.uris.indices.filter { batch.uris[it] in batch.grantItems }.toIntArray())
            }
        }
        state.putParcelableArrayList("starmark.incomingShares", ArrayList(batches))
    }

    fun restore(state: Bundle) {
        @Suppress("DEPRECATION")
        state.getParcelableArrayList<Bundle>("starmark.incomingShares")?.forEach { batch ->
            val id = batch.getString("id") ?: return@forEach
            val uris = batch.getStringArrayList("uris").orEmpty().map(Uri::parse)
            val grantItems = batch.getIntArray("grantItems")?.asSequence()?.mapNotNull { uris.getOrNull(it) }?.toSet().orEmpty()
            pending.addLast(Batch(id, uris, batch.getString("error"), batch.getString("mime"), grantItems))
        }
    }

    fun describe(batch: Batch): Map<String, Any?> {
        val items = batch.attachments ?: batch.uris.map { inspect(it, batch) }.also { batch.attachments = it }
        return mapOf("id" to batch.id, "items" to items.mapIndexed { index, file -> file.describe(index) }, "error" to batch.error)
    }

    fun attachment(batch: Batch?, id: String?, index: Int?, use: String): SharedAttachment {
        require(batch != null && batch.id == id) { "这次分享已结束" }
        val file = index?.let { batch.attachments?.getOrNull(it) } ?: error("找不到分享的文件")
        require(file.format.accepts(use)) { "此文件不支持所选用途" }
        requireReadable(file.uri, file.uri in batch.grantItems)
        return file
    }

    private fun requireReadable(uri: Uri, inGrantedClip: Boolean) {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT && !uri.authority.isNullOrBlank()) { "请选择分享面板中的文件" }
        val authority = uri.authority!!.substringAfterLast('@')
        require(authority !in ownAuthorities) { "无法读取应用内部地址" }
        if (context.checkUriPermission(uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION)
            == PackageManager.PERMISSION_GRANTED) return
        // Android can skip creating a URI grant when access already exists. In particular
        // this happens with exported public providers and a previously authorized gallery.
        val provider = context.packageManager.resolveContentProvider(authority, 0)
        val publiclyReadable = authority != MediaStore.AUTHORITY && provider?.exported == true &&
            provider.applicationInfo.uid != Process.myUid() && !provider.forceUriPermissions &&
            provider.readPermission == null && provider.pathPermissions.isNullOrEmpty()
        val authorizedGallery = inGrantedClip && authority == MediaStore.AUTHORITY &&
            context.checkSelfPermission(android.Manifest.permission.READ_MEDIA_IMAGES) == PackageManager.PERMISSION_GRANTED
        require(publiclyReadable || authorizedGallery) { "没有文件读取权限，请从原应用重新分享" }
    }

    private fun inspect(uri: Uri, batch: Batch): SharedAttachment {
        var title = "分享的文件"
        return try {
            requireReadable(uri, uri in batch.grantItems)
            val resolver = context.contentResolver
            val name = runCatching {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column >= 0 && cursor.moveToFirst()) cursor.getString(column) else null
                }
            }.getOrNull() ?: uri.lastPathSegment
            title = name?.substringAfterLast('/')?.substringAfterLast('\\')?.filter { it.code >= 32 }
                ?.trim()?.take(200)?.takeIf(String::isNotEmpty) ?: title
            val mime = runCatching { resolver.getType(uri) }.getOrNull() ?: batch.mime
            val header = resolver.openInputStream(uri)?.use { it.readNBytes(4096) } ?: error("无法读取分享的文件")
            val format = sharedFormat(header, title, mime)
            if (format != SharedFormat.Unknown && '.' !in title) title += "." + format.extension
            SharedAttachment(uri, title, format)
        } catch (_: SecurityException) {
            SharedAttachment(uri, title, SharedFormat.Unknown, "没有文件读取权限，请从原应用重新分享")
        } catch (e: IllegalArgumentException) {
            SharedAttachment(uri, title, SharedFormat.Unknown, e.message ?: "无法读取分享的文件")
        } catch (_: Exception) {
            SharedAttachment(uri, title, SharedFormat.Unknown, "无法读取分享的文件，请从原应用重新分享")
        }
    }
}
