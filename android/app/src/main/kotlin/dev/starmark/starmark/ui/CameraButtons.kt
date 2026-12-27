package dev.starmark.starmark.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.*
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun CameraHistoryButtons(state: Map<*, *>, command: UiCommand, glyphSize: Dp = 28.dp) {
    val ready = state.flag("ready")
    val interactive = state.editable()
    val history = state.obj("history")
    CameraCircle("撤销", "history.undo", MiuixIcons.Undo, ready && history.flag("canUndo"), interactive, glyphSize) { command.send("history.undo") }
    CameraCircle("重做", "history.redo", MiuixIcons.Redo, ready && history.flag("canRedo"), interactive, glyphSize) { command.send("history.redo") }
}

@Composable
internal fun CameraCircle(label: String, tag: String, icon: ImageVector, available: Boolean, interactive: Boolean, glyphSize: Dp = 28.dp, onClick: () -> Unit) {
    CameraGlassButton(label, tag, available && interactive, onClick = onClick) {
        Icon(icon, null, Modifier.size(glyphSize), tint = if (available) MiuixTheme.colorScheme.onSurface else MiuixTheme.colorScheme.disabledOnSurface)
    }
}

/** Layout owns the 48dp bounds; press feedback transforms only the rendered shell. */
@Composable
internal fun CameraGlassButton(label: String, tag: String, enabled: Boolean, width: androidx.compose.ui.unit.Dp = 48.dp, onClick: () -> Unit, content: @Composable () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    Box(
        Modifier.size(width, 48.dp).testTag(tag)
            .semantics { contentDescription = label }
            .clickable(interactionSource = interaction, indication = null, enabled = enabled, role = Role.Button,
                onClick = hapticClick(feedbackEnabled = tag != "navigation.back", onClick = onClick)),
        contentAlignment = Alignment.Center,
    ) {
        ChromeSurface(Modifier.fillMaxSize().padding(2.dp).stockPress(interaction, StockPressKind.Banner, enabled), cornerRadius = 22.dp,
            cornerKind = if (width == 48.dp) CornerKind.Circle else CornerKind.Capsule) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { content() }
        }
    }
}
