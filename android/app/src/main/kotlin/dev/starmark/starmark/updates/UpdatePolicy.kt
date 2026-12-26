package dev.starmark.starmark.updates

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.CancellationException

// Keep in sync with the release tags selected by AppUpdateService. A different
// source suffix alone does not make the same four-part version an upgrade.
private val tagPattern = Regex("""(Beta|Release)\.(\d{1,9})\.(\d{1,9})\.(\d{1,3})\.(\d{1,3})_[0-9A-Fa-f]{7}""")
private fun versionParts(tag: String): List<Int>? {
    val match = tagPattern.matchEntire(tag) ?: return null
    val parts = (2..5).map { match.groupValues[it].toInt() }
    val iteration = parts[3]
    return when (match.groupValues[1]) {
        "Beta" -> parts.takeIf { iteration in 50..99 || iteration in 500..999 }
        else -> parts.takeIf { parts[0] >= 1 && iteration == 0 }
    }
}

internal fun validUpdateVersion(tag: String) = versionParts(tag) != null

internal data class UpdateIdentity(
    val packageName: String,
    val version: String,
    val code: Long,
    val signers: Set<String>,
)

internal fun checkUpdateIdentity(installed: UpdateIdentity, incoming: UpdateIdentity, expected: String) {
    if (installed.packageName.isBlank() || incoming.packageName != installed.packageName)
        throw SecurityException("安装包与当前应用不匹配")
    if (installed.signers.isEmpty() || installed.signers.any { it.isBlank() } || incoming.signers != installed.signers)
        throw SecurityException("更新包签名不匹配，已停止安装")
    val old = versionParts(installed.version)
    val next = versionParts(expected)
    if (incoming.version != expected || next == null || old == null ||
        installed.version.startsWith("Release.") && !expected.startsWith("Release."))
        throw SecurityException("更新包版本不匹配，请重新检查更新")
    val firstDifference = next.indices.firstOrNull { old[it] != next[it] }
    if (incoming.code <= installed.code || firstDifference == null || next[firstDifference] < old[firstDifference])
        throw SecurityException("更新包版本不高于已安装版本")
}

internal const val MAX_UPDATE_BYTES = 256L * 1024 * 1024

internal fun checkDownloadActive(cancelled: () -> Boolean) {
    if (cancelled() || Thread.currentThread().isInterrupted) throw CancellationException("下载已取消")
}

internal inline fun <T> localUpdateIO(action: () -> T): T =
    try { action() } catch (e: IOException) {
        throw IllegalStateException("无法保存更新包，请检查存储空间后重试", e)
    }

/** The byte budget applies to actual reads too, including chunked responses. */
internal fun copyUpdate(
    input: InputStream,
    output: OutputStream,
    total: Long,
    progress: (Long, Long) -> Unit,
    cancelled: () -> Boolean,
    limit: Long = MAX_UPDATE_BYTES,
) {
    if (total > limit) throw SecurityException("更新包超过大小限制")
    if (total < -1 || total == 0L) throw IOException("更新包长度无效，请重新下载")
    val buffer = ByteArray(64 * 1024)
    var received = 0L
    var lastReport = System.nanoTime()
    var reported = 0L
    checkDownloadActive(cancelled)
    progress(0, total)
    while (true) {
        checkDownloadActive(cancelled)
        val count = input.read(buffer)
        if (count == -1) break
        checkDownloadActive(cancelled)
        received += count
        if (received > limit) throw SecurityException("更新包超过大小限制")
        if (total >= 0 && received > total) throw IOException("更新包长度异常，请重新下载")
        localUpdateIO { output.write(buffer, 0, count) }
        val now = System.nanoTime()
        if (now - lastReport >= 120_000_000L && received != total) {
            progress(received, total)
            reported = received
            lastReport = now
        }
    }
    checkDownloadActive(cancelled)
    if (received == 0L || total >= 0L && received != total)
        throw IOException("更新包下载不完整，请重新下载")
    if (reported != received) progress(received, total)
}
