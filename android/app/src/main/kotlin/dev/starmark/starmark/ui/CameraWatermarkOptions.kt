package dev.starmark.starmark.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.*
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun CameraWatermarkQuickControls(state: Map<*, *>, command: UiCommand, accent: Color, locationLabel: String? = null, sidePadding: Dp = 16.dp, faceHeight: Dp? = null, trailing: @Composable () -> Unit) {
    val enabled = state.obj("document").flag("enabled", true)
    val native = state.obj("native")
    val editable = state.editable()
    val options = state.obj("document").obj("xiaomiOptions")
    val metadata = state.obj("photo").obj("metadata")
    val supportsTime = native.flag("enabled") && native.flag("supportsTime")
    val supportsLocation = native.flag("enabled") && native.flag("supportsLocation")
    val hasTime = native.flag("timeAvailable", metadata.text("dateTime").isNotBlank())
    val locationTitle = locationLabel ?: if (native.text("locationKind") == "address") "地址" else "经纬度"
    val hasLocation = native.flag("locationAvailable")
    val locationReason = native.text("locationUnavailableReason").takeIf { it.isNotEmpty() }
    // Keep the controls mounted across templates. Unsupported options are disabled,
    // so rapid selection cannot remove/recreate the entire row or its glass source.
    Box(Modifier.fillMaxWidth().height(48.dp), contentAlignment = Alignment.Center) {
        Row(Modifier.fillMaxWidth().padding(horizontal = sidePadding), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            CameraWatermarkOption(
                "时间", "editor.showTime", MiuixIcons.Timer, options.flag("showTime", true),
                available = enabled && supportsTime && hasTime, editable = editable,
                unavailableReason = if (!supportsTime) "此水印不支持时间开关" else if (!hasTime) "照片没有拍摄时间" else null, accent = accent, faceHeight = faceHeight,
            ) { command.patch("拍摄时间显示", "xiaomiOptions" to mapOf("showTime" to !options.flag("showTime", true))) }
            CameraWatermarkOption(
                locationTitle, "editor.showLocation", MiuixIcons.Location, options.flag("showLocation", true),
                available = enabled && supportsLocation && hasLocation, editable = editable,
                unavailableReason = if (!supportsLocation) "此水印不支持位置开关" else locationReason, accent = accent, faceHeight = faceHeight,
            ) { command.patch("${locationTitle}显示", "xiaomiOptions" to mapOf("showLocation" to !options.flag("showLocation", true))) }
            }
            trailing()
        }
    }
}

@Composable
internal fun CameraWatermarkOption(title: String, tag: String, icon: ImageVector, selected: Boolean, available: Boolean, editable: Boolean, unavailableReason: String?, accent: Color, stateLabel: String? = null, faceHeight: Dp? = null, onClick: () -> Unit) {
    // A short resource/command lock blocks input without flashing the established
    // selected appearance. Only actual capability or metadata changes affect color.
    val enabled = available && editable
    val interactionSource = remember { MutableInteractionSource() }
    val foreground = when {
        !available -> MiuixTheme.colorScheme.disabledOnSurface
        selected -> Color(0xE6000000)
        else -> MiuixTheme.colorScheme.onSurface
    }
    Box(
        Modifier.heightIn(min = 48.dp)
            .clickable(interactionSource = interactionSource, indication = null, enabled = enabled, role = Role.Switch,
                onClick = hapticClick(toggleHaptic(selected), onClick = onClick))
            .semantics {
                toggleableState = if (selected) ToggleableState.On else ToggleableState.Off
                stateDescription = unavailableReason ?: stateLabel ?: if (selected) "已显示" else "已隐藏"
            }
            .testTag(tag),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            Modifier.background(if (selected && available) accent else MiuixTheme.colorScheme.surfaceContainer, MiuixCornerShape.Capsule)
                .then(if (faceHeight != null) Modifier.widthIn(min = if (tag == "editor.showLocation") 81.dp else 68.dp)
                    .heightIn(min = faceHeight).padding(start = 9.dp, end = 13.dp)
                    else Modifier.padding(start = 8.dp, end = 12.dp, top = 4.dp, bottom = 4.dp)),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
        ) {
            Icon(icon, null, Modifier.size(16.dp), tint = foreground)
            Text(title, fontSize = 13.sp, color = foreground, maxLines = 1)
        }
    }
}
