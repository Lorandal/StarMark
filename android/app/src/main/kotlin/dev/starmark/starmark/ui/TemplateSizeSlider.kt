package dev.starmark.starmark.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

/** Local staging avoids an OEM continuous transform; only a completed gesture commits. */
@Composable
internal fun TemplateSizeSlider(state: Map<*, *>, command: UiCommand) {
    val external = if (state.obj("native").flag("enabled")) state.obj("native").number("scale", 1f) else state.obj("document").number("scale", 1f)
    val selected = WatermarkSizePreset.entries.indices.minBy { kotlin.math.abs(WatermarkSizePreset.entries[it].scale - external) }
    val revision = state.longNumber("revision")
    val gesture = remember(revision, selected) { TemplateSizeGesture() }
    var value by remember(selected, revision) { mutableIntStateOf(selected) }
    val latestRevision by rememberUpdatedState(revision)
    val currentCommand by rememberUpdatedState(command)
    val enabled = state.editable()
    val haptics = LocalHapticFeedback.current
    val trackPath = remember { androidx.compose.ui.graphics.Path() }
    val colors = MiuixTheme.colorScheme
    fun stage(index: Int) {
        if (enabled && latestRevision == revision && value != index) {
            haptics.performHapticFeedback(if (index == 0 || index == 2)
                HapticFeedbackType.GestureThresholdActivate else HapticFeedbackType.TextHandleMove)
            value = index
        }
    }
    fun commit(index: Int) {
        if (enabled && latestRevision == revision && templateSizeSelectionChanges(external, index)) {
            currentCommand.send("interaction.cancel")
            currentCommand.patch("水印内容大小", "scale" to WatermarkSizePreset.entries[index].scale)
        }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("A", fontSize = 14.sp)
        Canvas(Modifier.weight(1f).height(48.dp).testTag("position.scale")
            .semantics { contentDescription = "内容大小"; stateDescription = WatermarkSizePreset.entries[value].title
                progressBarRangeInfo = ProgressBarRangeInfo(value.toFloat(), 0f..2f, 1)
                if (enabled) setProgress { next -> val index = next.roundToInt().coerceIn(0, 2); stage(index); commit(index); true } else disabled()
            }
            .pointerInput(enabled, revision, selected) {
                if (enabled) detectTapGestures { point -> val index = ((point.x - 14.dp.toPx()) / (size.width - 28.dp.toPx()).coerceAtLeast(1f) * 2).roundToInt().coerceIn(0, 2); stage(index); commit(index) }
            }
            .pointerInput(enabled, revision, selected) {
                if (enabled) detectHorizontalDragGestures(
                    onDragStart = { gesture.begin(revision, selected) },
                    onDragCancel = { gesture.cancel(); value = selected }, onDragEnd = { gesture.finish(latestRevision)?.let(::commit) },
                    onHorizontalDrag = { change, _ -> change.consume(); val index = ((change.position.x - 14.dp.toPx()) / (size.width - 28.dp.toPx()).coerceAtLeast(1f) * 2).roundToInt().coerceIn(0, 2); stage(index); gesture.update(value) },
                )
            }) {
            val inset = 14.dp.toPx(); val y = size.height / 2; val end = size.width - inset
            drawG2Track(trackPath, colors.onSurface.copy(alpha = .06f), Offset(inset, y), Offset(end, y), 28.dp.toPx())
            val x = inset + (end - inset) * value / 2
            drawG2Track(trackPath, colors.primary, Offset(inset, y), Offset(x, y), 28.dp.toPx())
            repeat(3) { i -> drawCircle(if (i <= value) Color.White.copy(alpha = .4f) else colors.onSurface.copy(alpha = .1f), 4.dp.toPx(), Offset(inset + (end - inset) * i / 2, y)) }
            drawCircle(Color.White, 10.dp.toPx(), Offset(x, y))
        }
        Text("A", fontSize = 28.sp)
    }
}

/** No document mutation until finish; revisions, cancellation and duplicate release are inert. */
internal class TemplateSizeGesture {
    private var revision: Long? = null
    private var initial = 1
    private var latest = 1
    fun begin(revision: Long, selected: Int) { this.revision = revision; initial = selected; latest = selected }
    fun update(index: Int) { if (revision != null) latest = index.coerceIn(0, 2) }
    fun cancel() { revision = null }
    fun finish(currentRevision: Long): Int? {
        val result = latest.takeIf { revision == currentRevision && it != initial }
        cancel()
        return result
    }
}

internal fun templateSizeSelectionChanges(external: Float, index: Int): Boolean =
    kotlin.math.abs(WatermarkSizePreset.entries[index].scale - external.toDouble()) >= .001
