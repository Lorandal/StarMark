// Compatible with compose-miuix-ui 0.9.5-rc08. Copyright 2026 compose-miuix-ui contributors.
// SPDX-License-Identifier: Apache-2.0
package top.yukonga.miuix.kmp.squircle

import androidx.compose.foundation.shape.AbsoluteRoundedCornerShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Shape
import top.yukonga.miuix.kmp.material.GlassShape
import top.yukonga.miuix.kmp.material.internal.InternalGraphicsResourceApi
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported

val LocalSquircleEnabled = staticCompositionLocalOf { true }

@Composable
@ReadOnlyComposable
fun isSquircleEnabled(): Boolean = LocalSquircleEnabled.current && isRuntimeShaderSupported()

// Miuix glass reads the resolved corner sizes to position its edge lighting. Keep the
// concrete GlassShape, including absolute corners and any custom extension, for that API.
@OptIn(InternalGraphicsResourceApi::class)
private fun GlassShape.resolveGlassCorners(enabled: Boolean): GlassShape =
    if (enabled || extension == 1f) this else withCircularCorners()

@InternalGraphicsResourceApi
fun Shape.withSquircleCorners(enabled: Boolean): Shape = when {
    this is GlassShape -> resolveGlassCorners(enabled)
    !enabled -> this
    this is AbsoluteRoundedCornerShape -> GlassShape(topStart, topEnd, bottomEnd, bottomStart).withAbsoluteCorners()
    this is RoundedCornerShape -> GlassShape(topStart, topEnd, bottomEnd, bottomStart)
    else -> this
}

@Composable
@OptIn(InternalGraphicsResourceApi::class)
fun rememberSquircleShape(shape: Shape): Shape {
    val enabled = isSquircleEnabled()
    return remember(shape, enabled) { shape.withSquircleCorners(enabled) }
}

@Composable
fun rememberSquircleShape(shape: GlassShape): GlassShape {
    val enabled = isSquircleEnabled()
    return remember(shape, enabled) { shape.resolveGlassCorners(enabled) }
}
