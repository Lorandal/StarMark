package dev.starmark.starmark

internal enum class SharedFormat(val kind: String, val mime: String, val extension: String) {
    Jpeg("photo", "image/jpeg", "jpg"), Png("photo", "image/png", "png"),
    Heif("photo", "image/heif", "heif"), Svg("image", "image/svg+xml", "svg"),
    Zip("zip", "application/zip", "zip"), Ttf("font", "font/ttf", "ttf"),
    Otf("font", "font/otf", "otf"), Unknown("unsupported", "", "");

    val region get() = this == Jpeg || this == Png || this == Svg
    fun accepts(use: String) = if (use == "region") region else use == kind && this != Svg && this != Unknown
}

private val pngMagic = byteArrayOf(0x89.toByte(), 80, 78, 71, 13, 10, 26, 10)
private val heifBrands = setOf("mif1", "msf1", "heic", "heix", "hevc", "hevx", "heim", "heis", "hevm", "hevs")
private val xmlComments = Regex("""<!--.*?(?:-->|\z)|<\?.*?(?:\?>|\z)""", RegexOption.DOT_MATCHES_ALL)
private val firstXmlElement = Regex("""<(?![!?/])([A-Za-z][\w:.-]*)\b""")

/** Providers frequently share every attachment as application/octet-stream. The consuming
 *  importer still performs its complete format, size and schema validation after routing. */
internal fun sharedFormat(header: ByteArray, title: String, declaredMime: String?): SharedFormat {
    if (header.size < 4) return SharedFormat.Unknown
    fun ascii(offset: Int) = String(header, offset, 4, Charsets.ISO_8859_1)
    if (header[0] == (-1).toByte() && header[1] == 0xd8.toByte() && header[2] == (-1).toByte()) return SharedFormat.Jpeg
    if (header.size >= 8 && pngMagic.indices.all { header[it] == pngMagic[it] }) return SharedFormat.Png
    when (ascii(0)) {
        "PK\u0003\u0004", "PK\u0005\u0006" -> return SharedFormat.Zip
        "OTTO" -> return SharedFormat.Otf
        "\u0000\u0001\u0000\u0000" -> return SharedFormat.Ttf
    }
    if (header.size >= 16 && ascii(4) == "ftyp") {
        val boxLength = (0..3).fold(0L) { n, i -> (n shl 8) + (header[i].toInt() and 255) }
        val end = if (boxLength == 0L) header.size else boxLength.coerceAtMost(header.size.toLong()).toInt()
        val brands = (8..end - 4 step 4).filter { it != 12 }.map(::ascii)
        if (brands.any { it == "avif" || it == "avis" }) return SharedFormat.Unknown
        if (brands.any(heifBrands::contains)) return SharedFormat.Heif
        return SharedFormat.Unknown
    }
    val xml = header.toString(Charsets.UTF_8).removePrefix("\uFEFF").trimStart()
    if (xml.startsWith('<')) {
        val root = firstXmlElement.find(xml.replace(xmlComments, ""))?.groupValues?.get(1)
        if (root == "svg" || root == null &&
            (title.endsWith(".svg", ignoreCase = true) || declaredMime == "image/svg+xml")) return SharedFormat.Svg
    }
    return SharedFormat.Unknown
}
