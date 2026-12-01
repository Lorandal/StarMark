package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import dev.starmark.starmark.ui.g2.SwitchPreference
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.TextButton

@Composable
internal fun PrivacyCopyDialog(show: Boolean, customScene: Boolean, command: UiCommand) {
    fun dismiss() = command.send("photo.privacy.cancel")
    ChromeDialog(show = show, title = "保存隐私副本", onDismissRequest = ::dismiss) {
        var hidePlace by rememberSaveable(show) { mutableStateOf(true) }
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SupportingText("仅保存静态 SDR JPEG。副本不含拍摄信息和可还原原件。")
            SwitchPreference(checked = hidePlace, onCheckedChange = { hidePlace = it },
                title = if (customScene) "移除模板水印" else "隐藏水印地点",
                summary = if (customScene) "模板可能含有写入文字或图形的地点。" else "原图和手动输入的文字仍会显示。",
                modifier = Modifier.testTag("privacy.location"))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton("取消", hapticClick { dismiss() }, Modifier.weight(1f))
                TextButton("保存副本", hapticClick { command.send("photo.privacy.save", "hidePlace" to hidePlace) },
                    Modifier.weight(1f).testTag("privacy.save"), colors = ButtonDefaults.textButtonColorsPrimary())
            }
        }
    }
}
