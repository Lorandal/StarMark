package dev.starmark.starmark.updates

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import javax.net.ssl.HttpsURLConnection

class UpdateFileProvider : FileProvider()

internal object UpdatePackage {
    private data class Approval(val packageName: String, val version: String, val file: File)
    @Volatile private var approval: Approval? = null
    private val cacheLock = Any()
    private var pendingCleaned = false

    /** Blocking. Pending data never enters the directory shared with the installer. */
    fun download(
        context: Context,
        url: String,
        version: String,
        progress: (Long, Long) -> Unit,
        cancelled: () -> Boolean,
    ): File {
        checkDownloadActive(cancelled)
        val route = UpdateRoute(url, version)
        val root = File(context.cacheDir, "updates")
        val directory = File(root, "verified")
        check(directory.mkdirs() || directory.isDirectory) { "无法创建更新目录，请检查存储空间" }
        val pending = synchronized(cacheLock) {
            // A killed process cannot run finally. Clean once, before any new transfer starts.
            if (!pendingCleaned) {
                root.listFiles()?.forEach {
                    if (it.name.startsWith("pending-") && it.extension == "apk") it.delete()
                }
                pendingCleaned = true
            }
            localUpdateIO { File.createTempFile("pending-", ".apk", root) }
        }
        try {
            fetch(route, pending, progress, cancelled)
            checkDownloadActive(cancelled)
            validate(context, pending, version)
            return synchronized(cacheLock) {
                checkDownloadActive(cancelled)
                val apk = File(directory, "$version.apk")
                localUpdateIO {
                    Files.move(pending.toPath(), apk.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
                }
                approval = Approval(context.packageName, version, apk)
                directory.listFiles()?.forEach { if (it != apk && it.extension == "apk") it.delete() }
                apk
            }
        } finally {
            pending.delete()
        }
    }

    private fun fetch(
        route: UpdateRoute,
        pending: File,
        progress: (Long, Long) -> Unit,
        cancelled: () -> Boolean,
    ) {
        var uri = route.initial
        repeat(6) {
            checkDownloadActive(cancelled)
            val connection = uri.toURL().openConnection() as HttpsURLConnection
            try {
                connection.apply {
                    instanceFollowRedirects = false
                    useCaches = false
                    connectTimeout = 10_000
                    readTimeout = 12_000
                    setRequestProperty("User-Agent", "StarMark-Update")
                    setRequestProperty("Accept-Encoding", "identity")
                }
                val status = connection.responseCode
                checkDownloadActive(cancelled)
                when (status) {
                    301, 302, 303, 307, 308 -> uri = route.redirect(uri, connection.getHeaderField("Location"))
                    200 -> {
                        if (connection.contentEncoding?.equals("identity", ignoreCase = true) == false)
                            throw IOException("更新包传输格式异常")
                        val total = connection.contentLengthLong
                        connection.inputStream.use { input ->
                            val output = localUpdateIO { pending.outputStream() }
                            try {
                                copyUpdate(input, output, total, progress, cancelled)
                                localUpdateIO { output.fd.sync() }
                            } finally {
                                localUpdateIO { output.close() }
                            }
                        }
                        return
                    }
                    else -> {
                        // GitLab's release alias can be rate limited independently of its package endpoint.
                        val fallback = route.genericFallback
                        if (uri == route.initial && fallback != null && (status == 429 || status == 404 || status in 500..599))
                            uri = fallback
                        else throw IOException("更新服务器暂时不可用（$status）")
                    }
                }
            } catch (failure: IOException) {
                checkDownloadActive(cancelled)
                throw IOException("更新包下载失败，请检查网络后重试", failure)
            } finally {
                connection.disconnect()
            }
        }
        throw SecurityException("更新下载地址跳转异常")
    }

    /** Blocking. Re-read the archive and installed identity on every cache hit. */
    fun verified(context: Context, version: String): File? = synchronized(cacheLock) {
        if (!validUpdateVersion(version)) return null
        val file = File(context.cacheDir, "updates/verified/$version.apk")
        if (approval?.version == version) approval = null
        if (!file.isFile) return null
        try {
            validate(context, file, version)
            approval = Approval(context.packageName, version, file)
            file
        } catch (_: SecurityException) {
            file.delete()
            null
        }
    }

    private fun validate(context: Context, file: File, version: String) {
        if (!file.isFile || Files.isSymbolicLink(file.toPath()) || file.length() !in 1..MAX_UPDATE_BYTES)
            throw SecurityException("更新包无效，请重新下载")
        val pm = context.packageManager
        val flags = PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong())
        fun PackageInfo.identity() = UpdateIdentity(
            packageName, versionName.orEmpty(), longVersionCode,
            signingInfo?.apkContentsSigners.orEmpty().map { it.toCharsString() }.toSet(),
        )
        val current = pm.getPackageInfo(context.packageName, flags).identity()
        val incoming = try {
            pm.getPackageArchiveInfo(file.absolutePath, flags)?.identity()
        } catch (failure: RuntimeException) {
            throw SecurityException("更新包校验失败，请重新下载", failure)
        } ?: throw SecurityException("更新包损坏或签名无效，请重新下载")
        checkUpdateIdentity(current, incoming, version)
    }

    /** Main thread only, after verified() on a worker. The OS performs the final install. */
    fun install(context: Activity, version: String, requestAccess: (Intent) -> Unit): Boolean {
        val apk = approval?.takeIf { it.packageName == context.packageName && it.version == version }?.file
            ?: throw SecurityException("更新包尚未通过校验，请重新下载")
        try {
            if (!context.packageManager.canRequestPackageInstalls()) {
                requestAccess(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.fromParts("package", context.packageName, null)))
                return false
            }
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", apk)
            context.startActivity(Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            return true
        } catch (failure: ActivityNotFoundException) {
            throw IllegalStateException("无法打开系统安装界面，请检查系统设置", failure)
        } catch (failure: SecurityException) {
            throw IllegalStateException("系统未允许安装更新，请检查安装权限", failure)
        }
    }
}
