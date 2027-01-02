// API-compatible adaptation of compose-miuix-ui 0.9.5-rc08; shared G2 fill and mask.
// Copyright 2026 compose-miuix-ui contributors. SPDX-License-Identifier: Apache-2.0
package top.yukonga.miuix.kmp.squircle

import androidx.compose.foundation.background
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection

private data class G2Shape(
    val ts: Dp,
    val te: Dp,
    val be: Dp,
    val bs: Dp,
    val extension: Float,
    val absolute: Boolean,
    val enabled: Boolean,
) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline = with(density) {
        val flip = !absolute && layoutDirection == LayoutDirection.Rtl
        Outline.Generic(Path().apply {
            addSquircleRect(
                size.width, size.height,
                (if (flip) te else ts).toPx(), (if (flip) ts else te).toPx(),
                (if (flip) bs else be).toPx(), (if (flip) be else bs).toPx(),
                extension, enabled,
            )
        })
    }
}

// Precompiled Miuix calls the modifier overloads as read-only composables. Keep the
// shape immutable for Compose's outline cache and do not insert slots at those sites.
@Composable
@ReadOnlyComposable
private fun g2(ts: Dp, te: Dp, be: Dp, bs: Dp, extension: Float, absolute: Boolean = false): Shape =
    G2Shape(
        sanitizeSquircleCornerDp(ts), sanitizeSquircleCornerDp(te),
        sanitizeSquircleCornerDp(be), sanitizeSquircleCornerDp(bs),
        extension, absolute, isSquircleEnabled(),
    )

private val Color.hasFill get() = isSpecified && alpha > 0f

private fun Modifier.mask(shape: Shape, color: Color): Modifier =
    clip(shape).let { if (color.hasFill) it.background(color) else it }

/** Share the original Surface mask with custom paint without changing its geometry. */
@Composable
internal fun rememberSquircleSurfaceShape(cornerRadius: Dp): Shape {
    val enabled = isSquircleEnabled()
    return remember(cornerRadius, enabled) {
        val r = sanitizeSquircleCornerDp(cornerRadius)
        G2Shape(r, r, r, r, SquircleDefaults.Extension, absolute = false, enabled = enabled)
    }
}

@Composable
@ReadOnlyComposable
fun Modifier.squircleBackground(color: Color, cornerRadius: Dp, extension: Float = SquircleDefaults.Extension): Modifier =
    squircleBackground(color, cornerRadius, cornerRadius, cornerRadius, cornerRadius, extension)

@Composable
@ReadOnlyComposable
fun Modifier.squircleBackground(
    color: Color, topStart: Dp, topEnd: Dp, bottomEnd: Dp, bottomStart: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = if (color.hasFill) background(color, g2(topStart, topEnd, bottomEnd, bottomStart, extension)) else this

@Composable
@ReadOnlyComposable
fun Modifier.squircleClip(cornerRadius: Dp, extension: Float = SquircleDefaults.Extension): Modifier =
    squircleClip(cornerRadius, cornerRadius, cornerRadius, cornerRadius, extension)

@Composable
@ReadOnlyComposable
fun Modifier.squircleClip(
    topStart: Dp, topEnd: Dp, bottomEnd: Dp, bottomStart: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = clip(g2(topStart, topEnd, bottomEnd, bottomStart, extension))

@Composable
@ReadOnlyComposable
fun Modifier.squircleSurface(color: Color, cornerRadius: Dp, extension: Float = SquircleDefaults.Extension): Modifier =
    squircleSurface(color, cornerRadius, cornerRadius, cornerRadius, cornerRadius, extension)

@Composable
@ReadOnlyComposable
fun Modifier.squircleSurface(
    color: Color, topStart: Dp, topEnd: Dp, bottomEnd: Dp, bottomStart: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = mask(g2(topStart, topEnd, bottomEnd, bottomStart, extension), color)

@Composable
@ReadOnlyComposable
fun Modifier.absoluteSquircleBackground(
    color: Color, topLeft: Dp, topRight: Dp, bottomRight: Dp, bottomLeft: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = if (color.hasFill) background(color, g2(topLeft, topRight, bottomRight, bottomLeft, extension, true)) else this

@Composable
@ReadOnlyComposable
fun Modifier.absoluteSquircleClip(
    topLeft: Dp, topRight: Dp, bottomRight: Dp, bottomLeft: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = clip(g2(topLeft, topRight, bottomRight, bottomLeft, extension, true))

@Composable
@ReadOnlyComposable
fun Modifier.absoluteSquircleSurface(
    color: Color, topLeft: Dp, topRight: Dp, bottomRight: Dp, bottomLeft: Dp,
    extension: Float = SquircleDefaults.Extension,
): Modifier = mask(g2(topLeft, topRight, bottomRight, bottomLeft, extension, true), color)
