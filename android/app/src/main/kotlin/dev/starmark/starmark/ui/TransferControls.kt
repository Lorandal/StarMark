package dev.starmark.starmark.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import dev.starmark.starmark.ui.g2.LinearProgressIndicator
import java.util.Locale
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

internal data class TransferAction(
    val label: String, val tag: String, val action: String, val enabled: Boolean = true,
    val args: Map<String, Any?> = emptyMap(),
)

/** Same adaptive pair as import results. Size both hit areas to the longer label. */
@Composable
internal fun TransferActions(
    secondary: TransferAction, primary: TransferAction, command: UiCommand,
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
    val horizontal = padding.calculateStartPadding(direction) + padding.calculateEndPadding(direction)
    // Leave at least a touch target of breathing room inside each padded action.
    // At accessibility scales the system's nonlinear font conversion can otherwise
    // leave a pair of short labels squeezed against each other in narrow sheets.
    val required = maxOf(width + horizontal, (touch + horizontal) * LocalDensity.current.fontScale.coerceAtLeast(1f))
    val buttons: @Composable (Modifier) -> Unit = { slot ->
        TextButton(secondary.label, hapticClick(feedbackEnabled = secondary.enabled) { command(secondary.action, secondary.args) },
            slot.testTag(secondary.tag), enabled = secondary.enabled, minHeight = touch)
        TextButton(primary.label, hapticClick(feedbackEnabled = primary.enabled) { command(primary.action, primary.args) },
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
internal fun TransferProgress(progress: Float?, tag: String) {
    val fraction = if (progress == null || LocalStarMarkEffects.current.reduceMotion) progress else {
        val spec = stockPressSpring(false)
        animateFloatAsState(progress, spring(spec.damping, spec.stiffness, visibilityThreshold = .001f),
            label = "transferProgress").value
    }
    LinearProgressIndicator(Modifier.fillMaxWidth().testTag(tag), progress = fraction)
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
