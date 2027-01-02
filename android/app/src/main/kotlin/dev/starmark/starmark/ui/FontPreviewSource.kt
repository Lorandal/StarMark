package dev.starmark.starmark.ui

/** Paths are resolved by the native host, never supplied by a document-provider URI. */
internal sealed interface FontPreviewSource {
    data class Asset(val path: String) : FontPreviewSource
    data class PrivateFile(val relativePath: String, val fingerprint: String) : FontPreviewSource
    data class MiSans(val fingerprint: String) : FontPreviewSource
    data object SystemDefault : FontPreviewSource
}

private val sha256 = Regex("[a-f0-9]{64}")
private const val miSansPath = "resources/StarFont/MiSansVF.ttf"

internal fun fontPreviewSource(font: Map<*, *>): FontPreviewSource? = when (font["source"]?.toString() ?: "bundled") {
    "bundled" -> {
        val asset = font["asset"]?.toString().orEmpty()
        val isMiSans = font["id"] == "mi-sans"
        when (font["kind"]) {
            "resource" -> {
                val fingerprint = font["fingerprint"] as? String
                if (isMiSans && font["path"] == miSansPath && fingerprint != null && sha256.matches(fingerprint)) {
                    FontPreviewSource.MiSans(fingerprint)
                } else null
            }
            "system" -> if (isMiSans && (font["path"] == null || font["path"] == "")) FontPreviewSource.SystemDefault else null
            "asset", null -> if (asset.startsWith("assets/fonts/") && !asset.contains('\\') &&
                asset.split('/').none { it == "." || it == ".." || it.isBlank() }
            ) FontPreviewSource.Asset("flutter_assets/$asset") else null
            else -> null
        }
    }
    "imported" -> {
        val id = font["id"]?.toString().orEmpty()
        val fingerprint = font["fingerprint"]?.toString().orEmpty()
        if (sha256.matches(fingerprint) && id == "imported-$fingerprint") {
            FontPreviewSource.PrivateFile("starmark/imported-fonts/$id.font", fingerprint)
        } else null
    }
    else -> null
}
