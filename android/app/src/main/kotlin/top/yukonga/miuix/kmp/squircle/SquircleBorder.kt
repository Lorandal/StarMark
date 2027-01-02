// API-compatible adaptation of compose-miuix-ui 0.9.5-rc08.
// Copyright 2026 compose-miuix-ui contributors. SPDX-License-Identifier: Apache-2.0
package top.yukonga.miuix.kmp.squircle

import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.unit.Dp

@Composable
@ReadOnlyComposable
fun Modifier.squircleBorder(
    width: Dp,
    color: Color,
    cornerRadius: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = fixedBorder(width, color, cornerRadius, extension, isSquircleEnabled())

@Composable
@ReadOnlyComposable
fun Modifier.squircleBorder(
    width: () -> Dp,
    color: () -> Color,
    cornerRadius: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = cachedBorder(width, color, cornerRadius, extension, isSquircleEnabled())

private fun Modifier.fixedBorder(width: Dp, color: Color, cornerRadius: Dp, extension: Float, enabled: Boolean): Modifier {
    if (!(width.value > 0f) || !width.value.isFinite() || !color.isSpecified || color.alpha <= 0f) return this
    return cachedBorder({ width }, { color }, cornerRadius, extension, enabled)
}

private fun Modifier.cachedBorder(
    width: () -> Dp,
    color: () -> Color,
    cornerRadius: Dp,
    extension: Float,
    enabled: Boolean,
): Modifier {
    return drawWithCache {
        val path = Path().apply {
            addSquircleRect(size.width, size.height, sanitizeSquircleCornerDp(cornerRadius).toPx(), extension, enabled)
        }
        // Keep the path for the current size when only the animated paint changes.
        var stroke = Stroke()
        onDrawWithContent {
            drawContent()
            val px = width().toPx()
            if (!px.isFinite() || px <= 0f) return@onDrawWithContent
            val ink = color()
            if (!ink.isSpecified || ink.alpha <= 0f) return@onDrawWithContent
            if (stroke.width != px * 2f) stroke = Stroke(px * 2f)
            clipPath(path) { drawPath(path, ink, style = stroke) }
        }
    }
}
