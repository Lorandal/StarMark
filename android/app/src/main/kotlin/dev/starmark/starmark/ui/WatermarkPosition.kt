package dev.starmark.starmark.ui

import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.flow.first

/** A user can browse a different category without applying a template. Follow an actual
 * selection change, but stay in Favorites/Recent when that shortcut contains the new style. */
internal fun watermarkCategory(
    groups: Map<String, List<Map<*, *>>>,
    selected: Map<*, *>?,
    browsing: String?,
    previousId: String?,
): String? {
    if (browsing != null && browsing in groups) {
        if (selected == null || selected.text("id") == previousId ||
            groups.getValue(browsing).any { it.text("id") == selected.text("id") }) return browsing
    }
    return selected?.text("category", "custom")?.takeIf { it in groups }
        ?: groups.keys.firstOrNull { it != "favoriteStyles" && it != "recentStyles" }
}

// The generation belongs to the editor, not to an individual category. Undoing B
// back to A must reveal A even if the last selection in A's saved row was also A.
internal data class WatermarkPosition(val category: String?, val select: (String) -> Unit, val request: String?)

@Composable
internal fun rememberWatermarkCategory(
    groups: Map<String, List<Map<*, *>>>,
    selected: Map<*, *>?,
): WatermarkPosition {
    var browsing by rememberSaveable { mutableStateOf<String?>(null) }
    var previousId by rememberSaveable { mutableStateOf<String?>(null) }
    var generation by rememberSaveable { mutableIntStateOf(0) }
    // Resolve before the first layout, including when a saved editor returns from the library.
    val active = watermarkCategory(groups, selected, browsing, previousId)
    val id = selected?.text("id")
    val current = if (id == previousId) generation else generation + 1
    SideEffect {
        browsing = active
        previousId = id
        generation = current
    }
    return WatermarkPosition(active, { browsing = it }, id?.let { "$current:$it" })
}

// Lazy item offsets start at zero after leading padding. Keep the entire tile out of
// both padding bands (the category rail fades and the gallery's floating header).
internal fun watermarkScrollDelta(offset: Int, size: Int, extent: Int): Int = when {
    size > extent -> offset
    offset < 0 -> offset
    offset + size > extent -> offset + size - extent
    else -> 0
}

private data class Viewport(val first: Int, val extent: Int, val delta: Int?)

@Composable
internal fun LazyListState.FollowWatermark(index: Int, request: String?) {
    RevealWatermark(this, index, request, ::scrollToItem) {
        val info = layoutInfo
        if (info.totalItemsCount <= index || info.visibleItemsInfo.isEmpty()) return@RevealWatermark null
        val extent = (info.viewportEndOffset - info.afterContentPadding).coerceAtLeast(1)
        val item = info.visibleItemsInfo.firstOrNull { it.index == index }
        Viewport(firstVisibleItemIndex, extent, item?.let { watermarkScrollDelta(it.offset, it.size, extent) })
    }
}

@Composable
internal fun LazyGridState.FollowWatermark(index: Int, request: String?) {
    RevealWatermark(this, index, request, ::scrollToItem) {
        val info = layoutInfo
        if (info.totalItemsCount <= index || info.visibleItemsInfo.isEmpty()) return@RevealWatermark null
        val extent = (info.viewportEndOffset - info.afterContentPadding).coerceAtLeast(1)
        val item = info.visibleItemsInfo.firstOrNull { it.index == index }
        Viewport(firstVisibleItemIndex, extent, item?.let { watermarkScrollDelta(it.offset.y, it.size.height, extent) })
    }
}

@Composable
private fun RevealWatermark(
    state: ScrollableState,
    index: Int,
    request: String?,
    seek: suspend (Int, Int) -> Unit,
    viewport: () -> Viewport?,
) {
    var handled by rememberSaveable { mutableStateOf<String?>(null) }
    val reduced = LocalStarMarkEffects.current.reduceMotion
    val target = request?.takeIf { index >= 0 }
    LaunchedEffect(state, target, index) {
        if (target == handled) return@LaunchedEffect
        // Restoring a previously browsed strip must not replay the same scroll request.
        val firstVisit = handled == null
        handled = target
        if (target == null || state.isScrollInProgress) return@LaunchedEffect
        val visible = snapshotFlow { viewport() }.first { it != null } ?: return@LaunchedEffect
        if (state.isScrollInProgress) return@LaunchedEffect
        val delta = visible.delta
        if (delta == null) {
            // Far target: measure it at the nearer edge, then expose its actual width/height.
            // This avoids animating through dozens of intermediate templates.
            seek(index, if (index > visible.first) 1 - visible.extent else 0)
            val correction = viewport()?.delta ?: 0
            if (correction != 0) state.scrollBy(correction.toFloat())
        } else if (delta != 0) {
            if (reduced || firstVisit) state.scrollBy(delta.toFloat())
            else state.animateScrollBy(delta.toFloat(), spring(dampingRatio = 1f, stiffness = stockPressSpring(false).stiffness))
        }
    }
}
