package dev.starmark.starmark.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.starmark.starmark.ui.g2.LinearProgressIndicator
import java.util.Locale
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

internal data class TransferAction(val label: String, val tag: String, val action: String, val enabled: Boolean = true)

/** Same adaptive pair as import results. Size both hit areas to the longer label. */
@Composable
internal fun TransferActions(
    secondary: TransferAction, primary: TransferAction, command: UiCommand, standalonePrimary: Boolean = false,
) {
    val gap = EditorSettingsDefaults.GroupSpacing
    val touch = EditorSettingsDefaults.TouchTarget
    val measurer = rememberTextMeasurer()
    val style = MiuixTheme.textStyles.button
    val width = with(LocalDensity.current) {
        maxOf(measurer.measure(secondary.label, style, maxLines = 1).size.width,
            measurer.measure(primary.label, style, maxLines = 1).size.width).toDp()
    }
    val padding = ButtonDefaults.InsideMargin
    val direction = LocalLayoutDirection.current
    val required = maxOf(touch, width + padding.calculateStartPadding(direction) + padding.calculateEndPadding(direction))
    val buttons: @Composable (Modifier) -> Unit = { slot ->
        TextButton(secondary.label, hapticClick(feedbackEnabled = secondary.enabled) { command.send(secondary.action) },
            slot.testTag(secondary.tag), enabled = secondary.enabled, minHeight = touch)
        if (standalonePrimary) {
            MainButton(primary.label, primary.tag, primary.enabled, slot.heightIn(min = touch), glassMaterial = true) {
                command.send(primary.action)
            }
        } else TextButton(primary.label, hapticClick(feedbackEnabled = primary.enabled) { command.send(primary.action) },
            slot.testTag(primary.tag), enabled = primary.enabled, minHeight = touch, colors = ButtonDefaults.textButtonColorsPrimary())
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (maxWidth >= required * 2 + gap) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(gap)) {
            buttons(Modifier.weight(1f))
        } else Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(gap)) {
            buttons(Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun TransferProgress(progress: Float?, tag: String) {
    val fraction = if (progress == null || LocalStarMarkEffects.current.reduceMotion) progress else {
        val spec = stockPressSpring(false)
        animateFloatAsState(progress, spring(spec.damping, spec.stiffness, visibilityThreshold = .001f),
            label = "transferProgress").value
    }
    LinearProgressIndicator(Modifier.fillMaxWidth().testTag(tag), progress = fraction)
}

/** The grid retains its first visible photo. Running actions stay outside the
 * scroll area, including when export starts from the last of hundreds of photos. */
@Composable
internal fun BoxWithConstraintsScope.BatchPhotoGrid(
    columns: Int, inset: PaddingValues, state: Map<*, *>, command: UiCommand, content: LazyGridScope.() -> Unit,
) {
    val running = state.obj("batch").flag("running")
    val gap = EditorSettingsDefaults.GroupSpacing
    val direction = LocalLayoutDirection.current
    val start = inset.calculateStartPadding(direction)
    val end = inset.calculateEndPadding(direction)
    val top = inset.calculateTopPadding()
    val bottom = inset.calculateBottomPadding()
    val available = (maxHeight - top - bottom).coerceAtLeast(0.dp)
    Column(Modifier.fillMaxSize()) {
        LazyVerticalGrid(columns = GridCells.Fixed(columns), modifier = Modifier.fillMaxWidth().weight(1f).testTag("screen.batch"),
            contentPadding = if (running) PaddingValues(start, top, end, gap) else inset,
            verticalArrangement = Arrangement.spacedBy(gap), horizontalArrangement = Arrangement.spacedBy(gap),
            content = content)
        if (running) Box(Modifier.padding(start = start, end = end, bottom = bottom).heightIn(max = available)) {
            BatchProgressCard(state, command)
        }
    }
}

@Composable
internal fun BatchProgressCard(state: Map<*, *>, command: UiCommand) {
    val batch = state.obj("batch")
    val running = batch.flag("running")
    val completed = batch.integer("completed")
    val total = batch.integer("total")
    val failed = batch.integer("failed")
    val gap = EditorSettingsDefaults.GroupSpacing
    EditorSettingsCard(Modifier.testTag("batch.progress"), insideMargin = PaddingValues(EditorSettingsDefaults.RowInset)) {
        // If a split window leaves very little height, open at the buttons and
        // allow the whole card to scroll. Completed cards live inside the grid.
        val scroll = if (running) Modifier.verticalScroll(rememberScrollState(), reverseScrolling = true) else Modifier
        Column(Modifier.fillMaxWidth().then(scroll), verticalArrangement = Arrangement.spacedBy(gap)) {
            Text(when {
                running -> if (total > 0) "正在导出 $completed / $total" else "正在导出"
                batch.flag("cancelled") -> "已停止后续导出"
                else -> "批量导出完成"
            }, fontSize = 17.sp, fontWeight = FontWeight.Medium)
            TransferProgress(if (total > 0) (completed.toFloat() / total).coerceIn(0f, 1f) else null, "batch.progress.bar")
            Column {
                SupportingText("已保存 ${(completed - failed).coerceAtLeast(0)} 张 · 失败 $failed 张")
                if (running) SupportingText(exportStageLabel(state.obj("export").text("stage")))
                if (running && state.obj("export").flag("highResolution")) SupportingText(HIGH_RESOLUTION_EXPORT_NOTICE)
            }
            if (running) TransferActions(
                TransferAction("停止后续照片", "batch.cancel", "batch.cancel"),
                TransferAction("后台导出", "batch.background", "batch.background"),
                command, standalonePrimary = true,
            )
        }
    }
}

private fun Map<*, *>.downloadFraction(): Double? {
    val total = longNumber("total")
    if (total <= 0L) return null
    return longNumber("done").coerceIn(0L, total).toDouble() / total
}

private fun byteSize(bytes: Long): String = when {
    bytes >= 1_000_000L -> String.format(Locale.getDefault(), "%.1f MB", bytes / 1_000_000.0)
    bytes >= 1_000L -> String.format(Locale.getDefault(), "%.1f KB", bytes / 1_000.0)
    else -> "$bytes B"
}

internal fun updateStatus(update: Map<*, *>): String? = when (update.text("phase")) {
    "downloading" -> update.downloadFraction()?.let { "正在下载 ${(it * 100).toInt()}%" } ?: "正在下载…"
    "cancelling" -> "正在取消下载…"
    "ready" -> "已下载，等待安装"
    "installing" -> "正在安装…"
    "failed" -> "更新失败"
    else -> if (update.flag("checking")) "正在检查…" else null
}

internal fun updateTitle(phase: String) = when (phase) {
    "" -> "发现新版本"
    "downloading" -> "正在下载更新"
    "cancelling" -> "正在取消下载"
    "ready" -> "下载完成"
    "installing" -> "正在安装更新"
    else -> "更新失败"
}

@Composable
internal fun UpdateTaskContent(update: Map<*, *>, command: UiCommand) {
    val phase = update.text("phase")
    val hide = TransferAction("关闭", "settings.update.hide", "update.hide")
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
        when (phase) {
            "downloading" -> {
                val total = update.longNumber("total")
                val done = update.longNumber("done").coerceAtLeast(0L)
                val fraction = update.downloadFraction()
                TransferProgress(fraction?.toFloat(), "settings.update.progress")
                val status = if (fraction == null) "已下载 ${byteSize(done)}"
                    else "${(fraction * 100).toInt()}% · ${byteSize(minOf(done, total))} / ${byteSize(total)}"
                SupportingText(status, Modifier.testTag("settings.update.size"))
                TransferActions(
                    TransferAction("取消", "settings.update.cancelDownload", "update.cancel"),
                    TransferAction("后台下载", "settings.update.background", "update.background"),
                    command,
                )
            }
            "ready" -> {
                val version = update.text("versionName")
                if (version.isNotBlank()) Text(version, style = MiuixTheme.textStyles.body1)
                TransferActions(hide.copy(label = "稍后"),
                    TransferAction("安装", "settings.update.install", "update.install"), command)
            }
            "installing", "cancelling" -> {
                TransferProgress(null, "settings.update.progress")
                TextButton(hide.label, hapticClick { command.send(hide.action) }, Modifier.fillMaxWidth().testTag(hide.tag),
                    minHeight = EditorSettingsDefaults.TouchTarget)
            }
            else -> {
                val error = update.text("error")
                if (error.isNotBlank()) Text(error, modifier = Modifier.fillMaxWidth().weight(1f, fill = false)
                    .heightIn(max = 240.dp).verticalScroll(rememberScrollState()).testTag("settings.update.error"),
                    style = MiuixTheme.textStyles.body1)
                TransferActions(hide, TransferAction("重试", "settings.update.retry", "update.retry"), command)
            }
        }
    }
}
