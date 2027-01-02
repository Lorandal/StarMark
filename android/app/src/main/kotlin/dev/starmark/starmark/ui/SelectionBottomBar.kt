package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun WatermarkSelectionBar(state: Map<*, *>, command: UiCommand, importTag: String,
    onDelete: (List<String>) -> Unit) {
    val selection = state.obj("watermarkSelection")
    val selecting = selection.flag("active")
    val enabled = state.editable()
    val frame = rememberBottomBarFrame(selecting, true)
    val effects = LocalStarMarkEffects.current
    val dark = MiuixTheme.colorScheme.background.luminance() < .5f
    val density = LocalDensity.current
    val bottomInset = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val underlay = remember(dark) {
        val bottom = if (dark) Color(0xf5000000) else Color(0xf5f3f3f3)
        Brush.verticalGradient(listOf(bottom.copy(alpha = 0f), bottom))
    }
    BoxWithConstraints(Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))) {
        val metrics = floatingNavigationMetrics(maxWidth.value, density.fontScale, 4)
        Column(Modifier.fillMaxWidth()
            .then(if (effects.systemGlass) Modifier.drawBehind { drawRect(underlay) } else Modifier)
            .windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom))
            .padding(top = if (effects.systemGlass) 20.dp else 8.dp,
                bottom = navigationBottomMargin(bottomInset.value).dp - bottomInset)) {
            Box(Modifier.fillMaxWidth().height(metrics.height.dp), contentAlignment = Alignment.Center) {
                if (frame.navigationAlpha > 0f) {
                    val interactive = enabled && !selecting && frame.navigationAlpha >= .99f
                    MiuiSelfBlurHost(radius = 50f * (1f - frame.navigationAlpha), accessible = interactive,
                        modifier = Modifier.fillMaxSize().padding(horizontal = 24.dp)
                            .testTag("watermark.navigationSurface").graphicsLayer {
                                compositingStrategy = CompositingStrategy.ModulateAlpha
                                alpha = frame.navigationAlpha
                                scaleX = frame.navigationScale; scaleY = frame.navigationScale
                            }.then(if (interactive) Modifier else Modifier.clearAndSetSemantics {})) {
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Box(Modifier.widthIn(max = 480.dp).fillMaxWidth().barPressGuard(interactive)) {
                                ChromeTextButton("导入水印文件", importTag, interactive) { command.send("style.import") }
                            }
                        }
                    }
                }
                FloatingActionSurface(frame, metrics.width.dp, metrics.height.dp, metrics.layerRadius(metrics.height.dp, density),
                    selecting, enabled, true, "watermark") { interactive ->
                    fun selectedIds() = styleRows(state).filter { it.flag("checked") }.map { it.text("id") }
                    SelectionActions(interactive, selection.integer("selectedCount") > 0, selection.flag("allSelected"),
                        onCancel = { command.send("watermark.selection.cancel") },
                        onToggleAll = { command.send("watermark.selection.all", "selected" to !selection.flag("allSelected")) },
                        onDelete = { onDelete(selectedIds()) },
                        onExport = { command.send("watermark.export", "ids" to selectedIds()) },
                        canDelete = selection.flag("canDelete"))
                }
            }
        }
    }
}
