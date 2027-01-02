package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.yukonga.miuix.kmp.basic.TabRow
import top.yukonga.miuix.kmp.blur.Backdrop
import top.yukonga.miuix.kmp.glass.GlassSegmentedTabRow
import top.yukonga.miuix.kmp.glass.GlassSegmentedTabRowDefaults
import top.yukonga.miuix.kmp.theme.MiuixTheme

// The tool pane records its children for the floating chrome. Sampling that recording
// here would feed the moving indicator back into its own glass. The pane is flat.
private class PaneFill(private val color: Color) : Backdrop {
    override val isCoordinatesDependent = false
    override fun DrawScope.drawBackdrop(
        density: Density,
        coordinates: LayoutCoordinates?,
        layerBlock: (GraphicsLayerScope.() -> Unit)?,
        downscaleFactor: Float,
    ) = drawRect(color)
}

@Composable
internal fun EditorSegmentedTabs(
    tabs: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    if (tabs.isEmpty()) return
    val effects = LocalStarMarkEffects.current
    val colors = MiuixTheme.colorScheme
    val background = colors.background
    val backdrop = remember(background) { PaneFill(background) }
    // Sheets already have their own glass. Never add a second blur or highlight rim.
    val material = effects.glass && !LocalGlassContainer.current
    val commit = hapticSelection(selectedIndex, onSelect)
    val select: (Int) -> Unit = { next ->
        if (enabled && next != selectedIndex) commit(next)
    }
    val state = if (enabled) Modifier else Modifier.clearAndSetSemantics {
        stateDescription = tabs.getOrNull(selectedIndex).orEmpty()
        disabled()
    }
    BoxWithConstraints(modifier.fillMaxWidth().then(state)) {
        val density = LocalDensity.current
        val height = maxOf(EditorSettingsDefaults.TouchTarget, with(density) { 24.sp.toDp() } + 12.dp)
        val slot = with(density) { 14.sp.toDp() } * tabs.maxOf { it.length } +
            GlassSegmentedTabRowDefaults.TabPaddingHorizontal * 2
        // The segmented labels are single-line. Use scrollable tabs if large type
        // or split screen would elide the options.
        if (maxWidth < slot * tabs.size + GlassSegmentedTabRowDefaults.TabGap * (tabs.size - 1) +
            GlassSegmentedTabRowDefaults.TrackPadding * 2) {
            TabRow(tabs, selectedIndex, select,
                Modifier.clip(MiuixCornerShape(height / 2, CornerKind.Capsule)),
                colors = glassTabColors(), height = height, cornerRadius = height / 2,
                minWidth = slot, maxWidth = maxOf(slot, maxWidth))
        } else {
            // Miuix owns the pressed/dragged indicator. Its onSelect runs on release
            // (or keyboard/accessibility activation), never for intermediate positions.
            GlassSegmentedTabRow(
                tabs, selectedIndex, select, backdrop, Modifier.fillMaxWidth(),
                surfaceAlpha = if (material) 1f else 0f,
                stroke = null, shadow = null,
                height = height + GlassSegmentedTabRowDefaults.TrackPadding * 2,
                trackColor = glassNestedFill(GlassSegmentedTabRowDefaults.restingTrackColor()),
                selectedContentColor = if (enabled) colors.onSurface else colors.disabledOnSurface,
                contentColor = if (enabled) colors.onSurfaceVariantSummary else colors.disabledOnSurface,
            )
        }
    }
}
