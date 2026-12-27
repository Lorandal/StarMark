package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

@Composable
internal fun EditorCanvas(
    state: Map<*, *>, modifier: Modifier, foldAlignment: FoldPhotoAlignment?, onViewport: (Rect, Rect, Float) -> Unit,
    trayInset: Dp = 0.dp,
) {
    val layout = state.obj("layout")
    val photo = state.obj("photo")
    val width = layout.number("width", photo.number("width", 1f)).coerceAtLeast(1f)
    val height = layout.number("height", photo.number("height", 1f)).coerceAtLeast(1f)
    val padding = 8.dp
    Column(modifier.padding(vertical = padding), horizontalAlignment = Alignment.CenterHorizontally) {
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            val ratio = width / height
            fun viewportAt(h: Dp) = foldAlignment?.viewport(maxWidth.value, h.value, padding.value)
                ?: EditorPhotoViewport(EditorPaneBounds(0f, 0f, maxWidth.value, h.value))
            // The Flutter texture keeps this size. Only the photo's presentation follows the drawer.
            val area = viewportAt(maxHeight).bounds
            val viewport = viewportAt((maxHeight - trayInset).coerceAtLeast(0.dp))
            val photo = viewport.fit(ratio)
            Box(Modifier.align(AbsoluteAlignment.TopLeft).inEditorPane(area), contentAlignment = AbsoluteAlignment.TopLeft) {
                Box(Modifier.inEditorPane(photo, area).testTag("editor.canvas").onGloballyPositioned { slot ->
                    val surface = slot.parentLayoutCoordinates ?: return@onGloballyPositioned
                    val root = slot.findRootCoordinates()
                    onViewport(root.localBoundingBoxOf(slot, clipBounds = false),
                        root.localBoundingBoxOf(surface, clipBounds = false), viewport.horizontalBias)
                })
            }
        }
    }
}
