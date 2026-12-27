package dev.starmark.starmark.ui

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import kotlinx.coroutines.flow.map

@Composable
internal fun separatingEditorFold(): FoldingFeature? {
    val activity = LocalActivity.current ?: return null
    val changes = remember(activity) {
        WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity).map { info ->
            info.displayFeatures.filterIsInstance<FoldingFeature>().firstOrNull {
                it.isSeparating || it.occlusionType == FoldingFeature.OcclusionType.FULL
            }
        }
    }
    return changes.collectAsStateWithLifecycle(initialValue = null).value
}

internal fun FoldingFeature.relativeTo(origin: Offset, density: androidx.compose.ui.unit.Density): EditorFold = with(density) {
    if (orientation == FoldingFeature.Orientation.VERTICAL)
        EditorFold(true, (bounds.left - origin.x).toDp().value, (bounds.right - origin.x).toDp().value)
    else EditorFold(false, (bounds.top - origin.y).toDp().value, (bounds.bottom - origin.y).toDp().value)
}

internal fun Modifier.inEditorPane(bounds: EditorPaneBounds, parent: EditorPaneBounds? = null) =
    absoluteOffset((bounds.left - (parent?.left ?: 0f)).dp, (bounds.top - (parent?.top ?: 0f)).dp)
        .size(bounds.width.dp, bounds.height.dp)
