package dev.starmark.starmark.ui

import android.text.format.Formatter
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.preference.ArrowPreference
import top.yukonga.miuix.kmp.theme.MiuixTheme

private fun Map<*, *>.resourceNames(): String = when {
    flag("watermarks") && flag("font") -> "更多水印和 MiSans 字体"
    flag("watermarks") -> "更多水印"
    flag("font") -> "MiSans 字体"
    else -> ""
}

@Composable
internal fun ResourceDownloadPreference(state: Map<*, *>, command: UiCommand) {
    val resources = state.obj("resources")
    val summary = when {
        resources.flag("running") -> "正在下载…"
        resources.text("error").isNotBlank() -> "下载失败"
        else -> resources.resourceNames().takeIf { it.isNotEmpty() }
    }
    ArrowPreference("资源下载", summary = summary, enabled = !state.flag("busy") || resources.flag("running"),
        modifier = Modifier.heightIn(min = EditorSettingsDefaults.RowMinHeight).testTag("settings.resources"),
        insideMargin = EditorSettingsDefaults.RowPadding,
        onClick = hapticClick { command.send("resources.open") })
}

@Composable
internal fun ResourceDownloadPrompt(state: Map<*, *>, command: UiCommand) {
    val current = state.obj("resources")
    val visible = current.flag("visible")
    // Keep the last visible phase in place while the dialog animates out.
    var previous by remember { mutableStateOf(current) }
    if (visible) SideEffect { previous = current }
    val resources = if (visible) current else previous
    val names = resources.resourceNames()
    val font = resources.flag("font")
    val checkUpdate = resources.flag("manual") && names.isEmpty()
    val running = resources.flag("running")
    val error = resources.text("error").trim()
    val totalBytes = resources.longNumber("totalBytes")
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    fun size(bytes: Long) = Formatter.formatShortFileSize(context, bytes)
    fun dismiss() = command.send("resources.dismiss")

    val title = when {
        checkUpdate && running -> "正在检查水印更新"
        checkUpdate && error.isNotEmpty() -> "检查更新失败"
        checkUpdate -> "检查水印更新"
        running -> "正在下载"
        error.isNotEmpty() -> "下载失败"
        names.isEmpty() -> "资源已就绪"
        else -> "下载$names"
    }
    val summary = if (running) names.takeIf { it.isNotEmpty() } else buildList {
        if (error.isNotEmpty()) {
            if (names.isNotEmpty()) add(names)
            add(error)
        }
        if (font) add("MiSans 字体从小米官网下载")
        if (names.isNotEmpty() && totalBytes > 0) add(size(totalBytes))
    }.joinToString("\n").takeIf { it.isNotEmpty() }
    ChromeDialog(show = visible, modifier = Modifier.testTag("resources.dialog"), title = title,
        summary = summary, onDismissRequest = if (running) null else ::dismiss) {
        when {
            running -> {
                val bytes = resources.longNumber("bytes").coerceAtLeast(0L)
                val total = resources.integer("total")
                val completed = resources.integer("completed").coerceIn(0, total.coerceAtLeast(0))
                val fraction = when {
                    totalBytes > 0 -> bytes.coerceAtMost(totalBytes).toFloat() / totalBytes
                    total > 1 -> completed.toFloat() / total
                    else -> null
                }
                // A collection has one transfer and many local installs. The
                // catalog is bookkeeping, so it must not count as a watermark.
                val status = when {
                    total > 0 && completed == total -> "正在载入资源"
                    totalBytes > 0 -> {
                        val percent = (bytes.coerceAtMost(totalBytes) * 100 / totalBytes).coerceAtMost(99L)
                        "$percent% · 共 ${size(totalBytes)}"
                    }
                    total > 1 -> "$completed / $total 项"
                    bytes > 0 -> "已下载 ${size(bytes)}"
                    else -> ""
                }
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
                    TransferProgress(fraction, "resources.progress")
                    if (status.isNotEmpty()) SupportingText(status, Modifier.testTag("resources.status"))
                    TextButton(if (checkUpdate) "取消" else "取消下载", hapticClick { command.send("resources.cancel") },
                        Modifier.fillMaxWidth().testTag("resources.cancel"), minHeight = EditorSettingsDefaults.TouchTarget)
                }
            }
            !checkUpdate && names.isEmpty() && error.isEmpty() ->
                TextButton("关闭", hapticClick { dismiss() }, Modifier.fillMaxWidth().testTag("resources.dismiss"),
                    minHeight = EditorSettingsDefaults.TouchTarget)
            else -> Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
                if (font) {
                    Box(Modifier.fillMaxWidth().heightIn(min = EditorSettingsDefaults.TouchTarget)
                        .testTag("resources.license")
                        .clickable(role = Role.Button, onClick = hapticClick {
                            runCatching {
                                uriHandler.openUri("https://hyperos.mi.com/font-download/MiSans%E5%AD%97%E4%BD%93%E7%9F%A5%E8%AF%86%E4%BA%A7%E6%9D%83%E8%AE%B8%E5%8F%AF%E5%8D%8F%E8%AE%AE.pdf")
                            }.onFailure {
                                android.widget.Toast.makeText(context, "无法打开许可协议，请检查浏览器", android.widget.Toast.LENGTH_SHORT).show()
                            }
                        }),
                        contentAlignment = Alignment.Center) {
                        Text("《MiSans 字体许可协议》", color = MiuixTheme.colorScheme.primary,
                            style = MiuixTheme.textStyles.body2, textAlign = TextAlign.Center)
                    }
                }
                val action = when {
                    error.isNotEmpty() -> "重试"
                    font -> "同意并下载"
                    checkUpdate -> "检查更新"
                    else -> "下载"
                }
                TransferActions(
                    TransferAction(if (checkUpdate) "取消" else "稍后", "resources.dismiss", "resources.dismiss"),
                    TransferAction(action, "resources.start", "resources.start"),
                    command,
                )
            }
        }
    }
}
