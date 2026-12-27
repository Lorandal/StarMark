package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import top.yukonga.miuix.kmp.basic.*
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.More
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun DraftDeleteDialog(ids: List<String>?, busy: Boolean, onDismiss: () -> Unit, onConfirm: (List<String>) -> Unit) {
    LibraryDeleteDialog(ids, busy, "草稿", "份草稿，原始照片将保留。", "draft", onDismiss,
        title = "确认删除草稿", onConfirm = onConfirm)
}

@Composable
internal fun LibraryDeleteDialog(ids: List<String>?, busy: Boolean, subject: String, summarySuffix: String,
    tagPrefix: String, onDismiss: () -> Unit,
    title: String = "确认删除$subject？", summary: String? = null,
    onConfirm: (List<String>) -> Unit) {
    var count by remember { mutableIntStateOf(0) }
    var remaining by remember { mutableIntStateOf(3) }
    val openedAt = remember(ids) { System.nanoTime() }
    LaunchedEffect(ids) {
        if (ids == null) return@LaunchedEffect
        count = ids.size
        remaining = 3
        while (remaining > 0) {
            delay(100)
            remaining = draftDeleteRemainingSeconds((System.nanoTime() - openedAt) / 1_000_000L)
        }
    }
    ChromeDialog(show = ids != null, title = title, summary = summary ?: "将删除选中的 ${ids?.size ?: count} $summarySuffix", onDismissRequest = onDismiss) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            TextButton("取消", hapticClick(onClick = onDismiss), Modifier.weight(1f).testTag("$tagPrefix.delete.cancel"))
            TextButton(if (remaining > 0) "确认（$remaining）" else "确认", hapticClick(feedbackEnabled = remaining == 0 && !busy) {
                if (ids != null && !busy && draftDeleteRemainingSeconds((System.nanoTime() - openedAt) / 1_000_000L) == 0) onConfirm(ids)
            },
                Modifier.weight(1f).testTag("$tagPrefix.delete.confirm"), enabled = remaining == 0 && !busy,
                colors = ButtonDefaults.textButtonColorsPrimary(color = MiuixTheme.colorScheme.error, textColor = Color.White,
                    disabledColor = MiuixTheme.colorScheme.disabledSecondaryVariant, disabledTextColor = MiuixTheme.colorScheme.disabledOnSecondaryVariant))
        }
    }
}

@Composable
internal fun StyleCard(style: Map<*, *>, busy: Boolean, command: UiCommand, afterApply: () -> Unit = {}) {
    val id = style.text("id")
    val selected = style.flag("selected")
    Card(Modifier.fillMaxWidth().testTag("style.$id"), colors = glassCardColors(), insideMargin = PaddingValues(12.dp), onClick = hapticClick(feedbackEnabled = !busy) { if (!busy) { command.send("style.apply", "id" to id); afterApply() } }) {
        PhotoThumbnail(style.text("image"), Modifier.fillMaxWidth().height(146.dp), style.text("title"))
        Row(Modifier.fillMaxWidth().padding(start = 5.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(style.text("title"), fontWeight = FontWeight.SemiBold)
                SupportingText(listOfNotNull(if (style.flag("native")) "原厂水印" else if (style.text("mode") == "frame") "外围边框" else "照片叠加", if (style.flag("custom")) "自定义" else null).joinToString(" · "))
            }
            if (selected) Badge { Text("使用中") }
            ChromeIconDropdownMenu(
                title = "样式操作",
                entry = DropdownEntry(listOf(
                    DropdownItem("应用样式", enabled = !busy, onClick = { command.send("style.apply", "id" to id); afterApply() }),
                    DropdownItem("导出完整 ZIP", enabled = !busy, onClick = { command.send("style.export", "id" to id) }),
                )), modifier = Modifier.testTag("style.$id.more"), enabled = !busy,
            ) { Icon(MiuixIcons.More, "样式操作") }
        }
    }
}
