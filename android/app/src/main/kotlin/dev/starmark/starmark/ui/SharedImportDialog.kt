package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

@Composable
internal fun SharedImportDialog(data: Map<*, *>, command: UiCommand) {
    val visible = data.rows("options").isNotEmpty()
    var lastChoice by remember { mutableStateOf(data) }
    SideEffect { if (visible) lastChoice = data }
    val choice = if (visible) data else lastChoice
    val token = choice["token"]
    fun dismiss() = command.send("share.cancel", "token" to token)

    ChromeDialog(visible, title = choice.text("title"), onDismissRequest = ::dismiss,
        modifier = Modifier.testTag("share.import")) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (option in choice.rows("options")) {
                val id = option.text("id")
                TextButton(option.text("label"), hapticClick {
                    command.send("share.choose", "token" to token, "id" to id)
                }, Modifier.fillMaxWidth().testTag("share.target.$id"), enabled = visible)
            }
            TextButton("取消", hapticClick { dismiss() }, Modifier.fillMaxWidth(), enabled = visible)
        }
    }
}
