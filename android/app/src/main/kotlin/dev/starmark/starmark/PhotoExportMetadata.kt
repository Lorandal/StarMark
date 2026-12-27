package dev.starmark.starmark

import androidx.exifinterface.media.ExifInterface

internal object PhotoExportMetadata {
    // Capture metadata remains factual even when the watermark text is edited. Do not
    // copy MakerNote/XMP/thumbnail offsets: they can refer to the old pixels or motion/HDR payload.
    private val captureTags = listOf(
        "Make", "Model", "LensMake", "LensModel", "LensSpecification", "LensSerialNumber", "BodySerialNumber",
        "DateTime", "DateTimeOriginal", "DateTimeDigitized", "OffsetTime", "OffsetTimeOriginal", "OffsetTimeDigitized",
        "SubSecTime", "SubSecTimeOriginal", "SubSecTimeDigitized", "ExposureTime", "FNumber", "ExposureProgram",
        "PhotographicSensitivity", "SensitivityType", "StandardOutputSensitivity", "RecommendedExposureIndex",
        "ISOSpeed", "ISOSpeedLatitudeyyy", "ISOSpeedLatitudezzz", "ShutterSpeedValue", "ApertureValue",
        "BrightnessValue", "ExposureBiasValue", "MaxApertureValue", "SubjectDistance", "MeteringMode", "LightSource",
        "Flash", "FocalLength", "FocalLengthIn35mmFilm", "FlashEnergy", "ExposureIndex", "SensingMethod",
        "FileSource", "SceneType", "CustomRendered", "ExposureMode", "WhiteBalance", "DigitalZoomRatio",
        "SceneCaptureType", "GainControl", "Contrast", "Saturation", "Sharpness", "SubjectDistanceRange",
        "Artist", "Copyright", "ImageDescription", "UserComment", "ImageUniqueID", "CameraOwnerName",
        "GPSVersionID", "GPSLatitudeRef", "GPSLatitude", "GPSLongitudeRef", "GPSLongitude", "GPSAltitudeRef",
        "GPSAltitude", "GPSTimeStamp", "GPSSatellites", "GPSStatus", "GPSMeasureMode", "GPSDOP", "GPSSpeedRef",
        "GPSSpeed", "GPSTrackRef", "GPSTrack", "GPSImgDirectionRef", "GPSImgDirection", "GPSMapDatum",
        "GPSDestLatitudeRef", "GPSDestLatitude", "GPSDestLongitudeRef", "GPSDestLongitude", "GPSDestBearingRef",
        "GPSDestBearing", "GPSDestDistanceRef", "GPSDestDistance", "GPSProcessingMethod", "GPSAreaInformation",
        "GPSDateStamp", "GPSDifferential", "GPSHPositioningError",
    )

    fun apply(source: ExifInterface?, output: ExifInterface, width: Int, height: Int, isSrgb: Boolean = true) {
        source?.let { original -> captureTags.forEach { tag ->
            original.getAttribute(tag)?.let { output.setAttribute(tag, it) }
        } }
        output.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
        output.setAttribute(ExifInterface.TAG_IMAGE_WIDTH, width.toString())
        output.setAttribute(ExifInterface.TAG_IMAGE_LENGTH, height.toString())
        output.setAttribute(ExifInterface.TAG_PIXEL_X_DIMENSION, width.toString())
        output.setAttribute(ExifInterface.TAG_PIXEL_Y_DIMENSION, height.toString())
        // P3 has no EXIF enum; the encoder's embedded ICC is authoritative.
        output.setAttribute(ExifInterface.TAG_COLOR_SPACE, if (isSrgb) "1" else "65535")
        output.setAttribute(ExifInterface.TAG_SOFTWARE, "StarMark ${BuildConfig.VERSION_NAME}")
    }
}
