// API-compatible adaptation of compose-miuix-ui 0.9.5-rc08 using StarMark G2 geometry.
// Copyright 2026 compose-miuix-ui contributors. SPDX-License-Identifier: Apache-2.0
package top.yukonga.miuix.kmp.squircle

import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.starmark.starmark.geometry.G2CornerGeometry
import dev.starmark.starmark.geometry.G2CornerProfile
import dev.starmark.starmark.geometry.G2PathSink

object SquircleDefaults {
    val Extension = G2CornerGeometry.EXTENSION
    val ExtensionMin = 1f
    val ExtensionMax = 2f
}

/** Keep Dp.Unspecified and unbounded radii out of the fallback corner scaling math. */
fun sanitizeSquircleCornerDp(value: Dp): Dp = when {
    !(value.value > 0f) -> 0.dp
    value.value > 1_048_576f -> 1_048_576.dp
    else -> value
}

fun Path.addSquircleRect(
    width: Float,
    height: Float,
    cornerRadius: Float,
    extension: Float = SquircleDefaults.Extension,
    squircleEnabled: Boolean = true,
) = addSquircleRect(width, height, cornerRadius, cornerRadius, cornerRadius, cornerRadius, extension, squircleEnabled)

/** Physical clockwise order. Use the same outline for popup reveals, fill, shadow and stroke. */
fun Path.addSquircleRect(
    width: Float,
    height: Float,
    topLeft: Float,
    topRight: Float,
    bottomRight: Float,
    bottomLeft: Float,
    extension: Float = SquircleDefaults.Extension,
    squircleEnabled: Boolean = true,
) {
    if (!width.isFinite() || !height.isFinite() || width <= 0 || height <= 0) return
    val half = minOf(width, height) / 2f
    fun radius(px: Float) = if (px > 0f) minOf(half, px) else 0f
    val tl = radius(topLeft)
    val tr = radius(topRight)
    val br = radius(bottomRight)
    val bl = radius(bottomLeft)
    val circle = width == height && tl == half && tr == half && br == half && bl == half
    if (!squircleEnabled || extension <= 1f || circle) {
        addRoundRect(RoundRect(0f, 0f, width, height, CornerRadius(tl), CornerRadius(tr), CornerRadius(br), CornerRadius(bl)))
        return
    }
    val span = if (extension.isNaN()) SquircleDefaults.Extension else extension.coerceAtMost(SquircleDefaults.ExtensionMax)
    addG2Corners(width, height, tl, tr, br, bl, span, G2CornerProfile.MiuixSurface)
}

internal fun Path.addG2Corners(
    width: Float,
    height: Float,
    tl: Float,
    tr: Float,
    br: Float,
    bl: Float,
    extension: Float,
    profile: G2CornerProfile = G2CornerProfile.Miuix,
) {
    G2CornerGeometry.write(object : G2PathSink {
        override fun moveTo(x: Float, y: Float) = this@addG2Corners.moveTo(x, y)
        override fun lineTo(x: Float, y: Float) = this@addG2Corners.lineTo(x, y)
        override fun arcTo(centerX: Float, centerY: Float, radius: Float, startDegrees: Float, sweepDegrees: Float) =
            this@addG2Corners.arcTo(androidx.compose.ui.geometry.Rect(centerX-radius,centerY-radius,
                centerX+radius,centerY+radius),startDegrees,sweepDegrees,false)
        override fun cubicTo(x1: Float, y1: Float, x2: Float, y2: Float, x: Float, y: Float) =
            this@addG2Corners.cubicTo(x1, y1, x2, y2, x, y)
        override fun close() = this@addG2Corners.close()
    }, width, height, tl, tr, br, bl, extension, profile)
}
