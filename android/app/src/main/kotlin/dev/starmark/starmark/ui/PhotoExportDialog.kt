package dev.starmark.starmark.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.maxLength
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.starmark.starmark.ui.g2.Slider
import dev.starmark.starmark.ui.g2.SwitchPreference
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.conflate
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.basic.TextButton
import top.yukonga.miuix.kmp.preference.TextFieldPreference
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun PhotoExportDialog(sheet: Map<*, *>, command: UiCommand) {
    val showing = sheet.isNotEmpty()
    var last by remember { mutableStateOf<Map<*, *>>(emptyMap<Any, Any>()) }
    if (showing) SideEffect { last = sheet }
    val data = if (showing) sheet else last
    val options = data.flag("options")
    val staticRetry = data.flag("staticRetry")
    val id = data.integer("id")
    val keyboard = LocalSoftwareKeyboardController.current
    fun dismiss() {
        if (showing && !data.flag("saving")) {
            keyboard?.hide()
            command.send("export.dismiss", "id" to id)
        }
    }
    ChromeDialog(showing, title = when {
        staticRetry -> "动态水印导出失败"
        options -> "导出设置"
        else -> "提醒"
    },
        modifier = Modifier.testTag(if (options) "export.options.dialog" else "export.confirm.dialog"),
        onDismissRequest = ::dismiss) {
        key(id) {
            val initialQuality = data.integer("quality", 100)
            val initialSize = data.integer("size", 100)
            val initialEmbedOriginal = data.flag("embedOriginal", true)
            var qualityText by rememberSaveable { mutableStateOf(initialQuality.toString()) }
            var sizeText by rememberSaveable { mutableStateOf(initialSize.toString()) }
            var embedOriginal by rememberSaveable { mutableStateOf(initialEmbedOriginal) }
            val quality = qualityText.toIntOrNull()?.takeIf { it in 1..100 }
            val size = sizeText.toIntOrNull()?.takeIf { it in 1..100 }
            val currentCommand by rememberUpdatedState(command)
            LaunchedEffect(id, showing, options) {
                if (showing && options) {
                    // The text and thumb follow the finger immediately. Coalesce bridge estimates.
                    var sent = Triple(initialQuality, initialSize, initialEmbedOriginal)
                    snapshotFlow { Triple(qualityText.toIntOrNull(), sizeText.toIntOrNull(), embedOriginal) }
                        .conflate().collect { draft ->
                            val (q, s, original) = draft
                            if (q != null && s != null && q in 1..100 && s in 1..100 && draft != sent) {
                                currentCommand.send("export.preview", "id" to id, "quality" to q, "size" to s,
                                    "embedOriginal" to original)
                                sent = Triple(q, s, original)
                                delay(85)
                            }
                        }
                }
            }
            val sizes = data.rows("dimensions")
            var showAllSizes by rememberSaveable { mutableStateOf(false) }
            val dimensions = (if (sizes.size > 3 && !showAllSizes) sizes.take(2) else sizes).map { row ->
                val pixels = "${row.integer("width")}×${row.integer("height")}px"
                if (sizes.size > 1) "$pixels（${row.integer("count")} 张）" else pixels
            }
            val enabled = showing && !data.flag("saving")
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
                Column(Modifier.weight(1f, fill = false).fillMaxWidth().verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (options) {
                        ExportPresets(data, quality, size, enabled, command) { q, s ->
                            qualityText = q.toString()
                            sizeText = s.toString()
                        }
                        ExportPercentControl("清晰度", "export.quality", qualityText, { qualityText = it }, enabled)
                        ExportPercentControl("尺寸大小", "export.size", sizeText, { sizeText = it }, enabled)
                        val previewCurrent = quality == initialQuality && size == initialSize &&
                            embedOriginal == initialEmbedOriginal
                        val bytes = data.longNumber("bytes", -1)
                        val message = when {
                            quality == null || size == null -> "请输入 1–100 的整数"
                            !previewCurrent -> "正在估算…"
                            else -> {
                                val fileSize = when {
                                    bytes in 0..9999 -> "预计小于 0.01 MB"
                                    bytes >= 10000 -> String.format(Locale.getDefault(), "预计 %.2f MB", bytes / 1_000_000.0)
                                    else -> data.text("error", "正在估算…")
                                }
                                (listOf(fileSize) + dimensions).joinToString(if (sizes.size > 1) "\n" else " · ")
                            }
                        }
                        SupportingText(message, Modifier.testTag("export.estimate"))
                        SwitchPreference(checked = embedOriginal, onCheckedChange = { embedOriginal = it },
                            title = "嵌入可恢复原片", enabled = enabled,
                            summary = if (embedOriginal) null else "关闭后，无法从导出的照片还原原片",
                            modifier = Modifier.testTag("export.embedOriginal"),
                            insideMargin = PaddingValues(vertical = 4.dp))
                    } else if (staticRetry) {
                        val details = buildList {
                            add("照片尚未保存。静态照片会保留水印，无法播放实况视频和声音。")
                            if (dimensions.isNotEmpty()) {
                                add("清晰度：$initialQuality%")
                                add("尺寸：" + dimensions.single())
                            }
                        }
                        Text(details.joinToString("\n"), style = MiuixTheme.textStyles.body1,
                            modifier = Modifier.fillMaxWidth().testTag("export.staticRetry.details"))
                    } else {
                        val lines = buildList {
                            val uncertain = data.integer("unconfirmedResults")
                            if (uncertain > 0)
                                add("有 $uncertain 张照片上次的保存结果待核对。请先查看系统相册，确认后将再次导出。")
                            if (initialQuality != 100 || initialSize != 100)
                                add(if (data.flag("batch")) "所有图片尺寸和清晰度均已修改：" else "图片尺寸和清晰度已修改：")
                            add("清晰度：$initialQuality%")
                            add(if (dimensions.isEmpty()) data.text("error", "正在计算尺寸…")
                                else "尺寸：" + dimensions.joinToString("\n"))
                        }
                        Text(lines.joinToString("\n"), style = MiuixTheme.textStyles.body1,
                            modifier = Modifier.fillMaxWidth().testTag("export.confirm.details"))
                    }
                    if (sizes.size > 3) TextButton(
                        if (showAllSizes) "收起尺寸" else "查看全部 ${sizes.size} 种尺寸",
                        hapticClick { showAllSizes = !showAllSizes }, Modifier.testTag("export.dimensions.expand"))
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
                    TextButton("取消", hapticClick { dismiss() }, Modifier.weight(1f).testTag("export.cancel"), enabled = enabled)
                    TextButton(if (staticRetry) "导出静态照片" else "确认", hapticClick {
                        keyboard?.hide()
                        if (options) command.send("export.apply", "id" to id, "quality" to quality, "size" to size,
                            "embedOriginal" to embedOriginal)
                        else if (staticRetry) command.send("export.confirm", "id" to id, "staticRetry" to true)
                        else command.send("export.confirm", "id" to id)
                    }, Modifier.weight(1f).testTag(when {
                        staticRetry -> "export.staticRetry"
                        options -> "export.apply"
                        else -> "export.confirm"
                    }),
                        enabled = enabled && (staticRetry || if (options) quality != null && size != null else sizes.isNotEmpty()),
                        colors = ButtonDefaults.textButtonColorsPrimary())
                }
            }
        }
    }
}

@Composable
private fun ExportPresets(data: Map<*, *>, quality: Int?, size: Int?, enabled: Boolean, command: UiCommand,
                          select: (Int, Int) -> Unit) {
    val presets = data.rows("presets")
    val names = presets.map { it.text("name") }
    val selected = presets.indexOfFirst { it.integer("quality") == quality && it.integer("size") == size }
    var edit by rememberSaveable { mutableStateOf(false) }
    val nameField = rememberTextFieldState()
    val id = data.integer("id")
    ChromeDropdownPreference(names + (if (presets.isEmpty()) "保存为预设…" else "管理预设…"), selected, "导出预设",
        enabled = enabled, modifier = Modifier.testTag("export.presets")) { index ->
        val preset = presets.getOrNull(index)
        if (preset == null) {
            nameField.setTextAndPlaceCursorAtEnd(names.getOrNull(selected).orEmpty())
            edit = true
        } else {
            select(preset.integer("quality"), preset.integer("size"))
            edit = false
        }
    }
    if (edit) {
        val name = nameField.text.toString()
        val focus = LocalFocusManager.current
        EditorSettingsCard {
            TextFieldPreference(nameField, "预设名称",
                modifier = Modifier.testTag("export.preset.name"),
                enabled = enabled, insideMargin = EditorSettingsDefaults.RowPadding,
                placeholder = "输入名称", inputTransformation = InputTransformation.maxLength(40),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                onKeyboardAction = { focus.clearFocus() })
        }
        val existing = name.trim() in names
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (existing) TextButton("删除预设", hapticClick {
                command.send("export.preset.remove", "id" to id, "name" to name.trim())
                edit = false
            }, Modifier.weight(1f).testTag("export.preset.remove"), enabled = enabled)
            TextButton(if (existing) "覆盖预设" else "保存预设", hapticClick {
                command.send("export.preset.save", "id" to id, "name" to name.trim(), "quality" to quality, "size" to size)
                edit = false
            }, Modifier.weight(1f).testTag("export.preset.save"),
                enabled = enabled && name.isNotBlank() && quality != null && size != null)
        }
    }
}

@Composable
private fun ExportPercentControl(label: String, tag: String, text: String, change: (String) -> Unit, enabled: Boolean) {
    val colors = MiuixTheme.colorScheme
    val shape = MiuixCornerShape(10.dp)
    val focus = LocalFocusManager.current
    var focused by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        Text(label, style = MiuixTheme.textStyles.body1)
        Row(Modifier.fillMaxWidth().heightIn(min = EditorSettingsDefaults.TouchTarget),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
            Slider((text.toIntOrNull() ?: 1).coerceIn(1, 100).toFloat(),
                { change(it.roundToInt().coerceIn(1, 100).toString()) },
                modifier = Modifier.weight(1f).testTag("$tag.slider").semantics { contentDescription = label },
                enabled = enabled, valueRange = 1f..100f, steps = 98)
            BasicTextField(value = text, onValueChange = { input ->
                if (input.length <= 3 && input.all { it in '0'..'9' }) change(input)
            }, singleLine = true, enabled = enabled,
                modifier = Modifier.width((54.dp * LocalDensity.current.fontScale + 24.dp).coerceIn(78.dp, 120.dp)).testTag("$tag.input")
                    .semantics { contentDescription = "$label，百分比" }.onFocusChanged { focused = it.isFocused },
                textStyle = MiuixTheme.textStyles.body1.copy(color = colors.onSurface, textAlign = TextAlign.End),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                cursorBrush = SolidColor(colors.primary),
                decorationBox = { input ->
                    Row(Modifier.fillMaxWidth().heightIn(min = EditorSettingsDefaults.TouchTarget).background(glassNestedFill(colors.surfaceContainerHigh), shape)
                        .border(1.dp, if (focused) colors.primary else Color.Transparent, shape).padding(horizontal = 10.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd,
                            propagateMinConstraints = true) { input() }
                        Text("%", style = MiuixTheme.textStyles.body1, maxLines = 1)
                    }
                })
        }
    }
}
