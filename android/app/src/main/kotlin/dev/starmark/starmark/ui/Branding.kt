package dev.starmark.starmark.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import dev.starmark.starmark.R
import top.yukonga.miuix.kmp.basic.TopAppBarState
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun StarMarkLogo(modifier: Modifier = Modifier) {
    val dark = MiuixTheme.colorScheme.background.luminance() < .5f
    Image(
        painterResource(if (dark) R.drawable.starmark_logo else R.drawable.starmark_logo_honey),
        "StarMark", modifier.aspectRatio(500f / 109.53f),
        colorFilter = if (dark) ColorFilter.tint(Color.White) else null,
    )
}

// Draw below the scrolling content so the glass header samples the same
// almond backdrop. A fixed fade height keeps the wash still during collapse.
internal fun Modifier.homeBackground(base: Color): Modifier {
    if (base.luminance() < .5f) return background(base)
    return background(base).drawWithCache {
        val height = 260.dp.toPx()
        val band = Size(size.width, height)
        fun glow(color: Color) = Brush.radialGradient(
            listOf(color, color.copy(alpha = 0f)), center = Offset.Zero, radius = 1f,
        )
        val rose = glow(Color(0xFFFAEEE8))
        val cream = glow(Color(0xFFFFF8E6))
        val almond = glow(Color(0xFFFFF2DC))
        val fade = Brush.verticalGradient(
            .15f to base.copy(alpha = 0f), .46f to base.copy(alpha = .13f), 1f to base,
            endY = height,
        )
        onDrawBehind {
            clipRect(bottom = minOf(height, size.height)) {
                fun ellipse(brush: Brush, x: Float, y: Float, rx: Float, ry: Float) {
                    withTransform({
                        translate(band.width * x, height * y)
                        scale(band.width * rx, height * ry, Offset.Zero)
                    }) { drawRect(brush, Offset(-1f, -1f), Size(2f, 2f)) }
                }
                drawRect(Color(0xFFFFFEFC), size = band)
                ellipse(cream, 1f, 1.2f, .63f * .94f, .75f * .94f)
                ellipse(rose, .1f, 1.15f, .83f * .93f, .97f * .93f)
                ellipse(almond, .95f, -.2f, .68f * .95f, .88f * .95f)
                drawRect(fade, size = band)
            }
        }
    }
}

@Composable
internal fun BrandTopBar(state: TopAppBarState? = null, compact: Boolean = false) {
    val density = LocalDensity.current
    val expanded = 96f + (density.fontScale - 1f).coerceAtLeast(0f) * 16f
    val collapseRange = expanded - 60f
    val limit = with(density) { -collapseRange.dp.toPx() }
    SideEffect { state?.heightOffsetLimit = limit }
    val fraction = if (compact) 1f else state?.collapsedFraction?.coerceIn(0f, 1f) ?: 0f
    Column(Modifier.fillMaxWidth().statusBarsPadding().height((expanded - collapseRange * fraction).dp).padding(start = 28.dp, end = 24.dp, top = (24f - 10f * fraction).dp).testTag("home.brandHeader")) {
        StarMarkLogo(Modifier.width((174f - 54f * fraction).dp))
    }
}
