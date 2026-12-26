package dev.starmark.starmark.updates

import java.net.URI
import java.net.URISyntaxException
import java.net.URLDecoder
import java.nio.charset.StandardCharsets

internal fun isAllowedUpdateDownloadUrl(url: String): Boolean = releaseAsset(url) != null

private data class ReleaseAsset(val uri: URI, val tag: String, val name: String)

private fun releaseAsset(url: String): ReleaseAsset? {
    val uri = try {
        URI(url)
    } catch (_: URISyntaxException) {
        return null
    }
    if (uri.scheme != "https" || uri.isOpaque || uri.rawUserInfo != null ||
        uri.port != -1 || uri.rawQuery != null || uri.rawFragment != null ||
        uri.rawAuthority != uri.host
    ) return null

    val parts = uri.rawPath?.split('/') ?: return null
    val releaseParts = when {
        uri.host == "github.com" && parts.size == 7 &&
            parts.take(5) == listOf("", "Lorandal", "StarMark", "releases", "download") ->
            parts[5] to parts[6]
        uri.host == "gitlab.com" && parts.size == 8 &&
            parts.take(5) == listOf("", "Lorandal", "StarMark", "-", "releases") &&
            parts[6] == "downloads" -> parts[5] to parts[7]
        uri.host == "gitlab.com" && parts.size == 10 &&
            parts.take(4) == listOf("", "api", "v4", "projects") &&
            parts[4].replace("%2f", "%2F") == "Lorandal%2FStarMark" &&
            parts[5] == "packages" && parts[6] == "generic" &&
            parts[7] in listOf("starmark-beta", "starmark-release") -> parts[8] to parts[9]
        else -> return null
    }
    val tag = safeDownloadSegment(releaseParts.first) ?: return null
    val filename = safeDownloadSegment(releaseParts.second) ?: return null
    if (filename.length <= 4 || !filename.endsWith(".apk")) return null
    return ReleaseAsset(uri, tag, filename)
}

private fun safeDownloadSegment(raw: String): String? {
    val decoded = try {
        // '+' is literal in a URL path; URLDecoder otherwise treats it as a form space.
        URLDecoder.decode(raw.replace("+", "%2B"), StandardCharsets.UTF_8.name())
    } catch (_: IllegalArgumentException) {
        return null
    }
    if (decoded.isEmpty() || decoded == "." || decoded == ".." ||
        decoded.any { !it.isLetterOrDigit() && it !in "._-+ " }
    ) return null
    return decoded
}

/** Tie the first URL and every redirect to one StarMark release and ABI. */
internal class UpdateRoute(url: String, version: String) {
    private val asset = releaseAsset(url) ?: invalid()
    val initial = asset.uri
    private val channel = version.substringBefore('.').lowercase()
    val genericFallback: URI?
        get() = if (initial.host == "gitlab.com" && initial.path.startsWith("/Lorandal/"))
            URI("https://gitlab.com/api/v4/projects/Lorandal%2FStarMark/packages/generic/" +
                "starmark-$channel/${asset.tag}/${asset.name}") else null

    init {
        if (!validUpdateVersion(version) || asset.tag != version ||
            !Regex("StarMark-${Regex.escape(version)}(?:-(?:arm64-v8a|armeabi-v7a|x86_64|universal))?\\.apk").matches(asset.name) ||
            !matchesChannel(initial)) invalid()
    }

    private fun matchesChannel(uri: URI) = !uri.rawPath.startsWith("/api/") ||
        uri.rawPath.contains("/packages/generic/starmark-$channel/")

    fun redirect(from: URI, location: String?): URI {
        if (location.isNullOrBlank() || location.length > 8192) invalid()
        val next = try { from.resolve(URI(location)) } catch (_: URISyntaxException) { invalid() }
        val target = releaseAsset(next.toString())
        if (target != null && target.uri.host == initial.host && target.name == asset.name &&
            target.tag == asset.tag && matchesChannel(next)) return next
        // GitHub's temporary signed URLs carry a query and the immutable repository ID.
        if (initial.host == "github.com" && next.scheme == "https" && next.rawAuthority == next.host &&
            next.host in setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com") &&
            next.rawFragment == null && !next.rawQuery.isNullOrBlank() &&
            Regex("/github-production-release-asset/1451046561/[A-Za-z0-9_-]+").matches(next.rawPath)) return next
        invalid()
    }

    private fun invalid(): Nothing = throw SecurityException("更新下载地址无效，请重新检查更新")
}
