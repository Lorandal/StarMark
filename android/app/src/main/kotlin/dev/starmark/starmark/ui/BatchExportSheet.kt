package dev.starmark.starmark.ui

import android.graphics.BitmapFactory
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.starmark.starmark.ui.g2.CircularProgressIndicator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.ButtonDefaults
import top.yukonga.miuix.kmp.basic.Checkbox
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.TabRow
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.ChevronForward
import top.yukonga.miuix.kmp.icon.extended.Close
import top.yukonga.miuix.kmp.preference.ArrowPreference
import top.yukonga.miuix.kmp.theme.MiuixTheme

private val Gap = EditorSettingsDefaults.GroupSpacing
private val Touch = EditorSettingsDefaults.TouchTarget

/** One overlay for the editor's export flow. Only the session owns selection,
 * watermark and output settings. Keep its last frame during the exit spring. */
@Composable
internal fun BatchExportSheet(state: Map<*, *>, command: UiCommand) {
    val visible = state.obj("batch").flag("showExport") && state.text("page") != "watermarks"
    var retained by remember { mutableStateOf<Map<*, *>>(emptyMap<Any, Any>()) }
    if (!visible && retained.isEmpty()) return
    if (visible) SideEffect { retained = state }
    val snapshot = if (visible) state else retained
    val batch = snapshot.obj("batch")
    val running = batch.flag("running")
    val result = !running && batch.text("resultMessage").isNotBlank()
    val preview = !running && !result && batch.text("previewId").isNotBlank()
    val setup = !running && !result && !preview
    val unified = batch.text("mode") == "unified"
    val photos = remember(batch["items"]) { batch.rows("items") }
    val selected = remember(photos) { photos.filter { it.flag("selected") } }
    val enabled = visible && !snapshot.flag("busy")
    var choosing by rememberSaveable(unified, visible) { mutableStateOf(unified && selected.isEmpty()) }
    val strip = rememberLazyListState()
    fun dismiss() {
        if (!visible) return
        when {
            preview -> command.send("batch.preview")
            setup && unified && choosing && selected.isNotEmpty() -> choosing = false
            else -> command.send("batch.dismissExport")
        }
    }
    val title = when {
        running -> "正在导出"
        result -> "导出结果"
        preview -> "导出预览"
        else -> "导出照片"
    }
    val all = photos.isNotEmpty() && selected.size == photos.size
    val toggleAll = { command.send("batch.selectAll", "selected" to !all) }
    // Keep a new callback identity when the panel changes depth. A local
    // function reference can compare equal even with an older captured mode.
    ChromeBottomSheet(show = visible, title = title, modifier = Modifier.testTag("screen.batch"),
        onDismissRequest = { dismiss() }, onDismissFinished = { retained = emptyMap<Any, Any>() },
        startAction = {
            IconButton(hapticClick { dismiss() }, modifier = Modifier.size(Touch).testTag("batch.export.close")) {
                Icon(MiuixIcons.Close, if (preview) "关闭预览" else "关闭导出面板", Modifier.size(22.dp))
            }
        },
        endAction = {
            if (setup) {
                if (unified && selected.isNotEmpty()) SheetLink(if (choosing) "完成" else "选照片", "batch.choosePhotos", enabled) {
                    choosing = !choosing
                } else SheetLink(if (all) "全不选" else "全选", "batch.selectAll", enabled && photos.isNotEmpty(), toggleAll)
            }
        },
    ) {
        val motion = if (LocalStarMarkEffects.current.reduceMotion) Modifier else Modifier.animateContentSize(
            animationSpec = spring(dampingRatio = .99f, stiffness = stockPressSpring(false).stiffness),
            alignment = Alignment.BottomCenter,
        )
        Box(Modifier.fillMaxWidth().then(motion)) {
            when {
                running -> BatchRunning(batch, snapshot.obj("export"), command)
                result -> BatchResult(batch, photos, enabled, command)
                else -> {
                    val canConfigure = enabled && selected.isNotEmpty()
                    val canExport = canConfigure && (!unified || batch.text("unifiedId").isNotBlank())
                    val current = selected.firstOrNull { it.text("id") == batch.text("currentId") } ?: selected.firstOrNull()
                    val secondary = if (preview) TransferAction("返回编辑", "batch.preview.back", "batch.dismissExport", enabled)
                        else TransferAction("预览", "batch.preview", "batch.preview", canExport, mapOf("id" to current?.text("id")))
                    SheetBody(footer = {
                        TransferActions(secondary, TransferAction("导出 ${selected.size} 张", "batch.export", "batch.export", canExport), command)
                    }) {
                        if (preview) {
                            BatchPreview(snapshot, selected, unified, command)
                        } else {
                            val mode = if (unified) 1 else 0
                            TabRow(listOf("各自水印", "统一水印"), mode, hapticSelection(mode) {
                                if (enabled && it != mode) command.send("batch.mode", "mode" to if (it == 0) "each" else "unified")
                            }, Modifier.testTag("batch.mode"), colors = glassTabColors())
                            if (unified) {
                                val style = styleRows(snapshot).firstOrNull { it.text("id") == batch.text("unifiedId") }
                                EditorSettingsCard {
                                    ArrowPreference("选择水印", enabled = canConfigure, summary = batch.text("unifiedTitle").ifBlank { null },
                                        modifier = Modifier.heightIn(min = EditorSettingsDefaults.RowMinHeight).sheetAction("batch.styles", canConfigure),
                                        insideMargin = EditorSettingsDefaults.RowPadding,
                                        onClick = hapticClick { command.send("batch.pickStyle") },
                                        endActions = {
                                            val image = style?.text("image").orEmpty()
                                            if (image.isNotBlank()) PhotoThumbnail(image, Modifier.size(55.dp, 44.dp),
                                                contentScale = ContentScale.Fit, cornerRadius = 4.dp)
                                        })
                                }
                                if (choosing && selected.isNotEmpty()) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                    SupportingText("已选 ${selected.size} 张", Modifier.weight(1f))
                                    SheetLink(if (all) "全不选" else "全选", "batch.selectAll", enabled && photos.isNotEmpty(), toggleAll)
                                }
                            }
                            if (!unified || choosing || selected.isEmpty()) BatchSelection(photos, strip, unified, enabled, command)
                            val settings = snapshot.obj("settings")
                            val quality = settings.integer("exportQualityPercent", 100)
                            val size = settings.integer("exportSizePercent", 100)
                            EditorSettingsCard {
                                ArrowPreference("导出设置", summary = "清晰度 $quality% · 尺寸 $size%",
                                    modifier = Modifier.heightIn(min = EditorSettingsDefaults.RowMinHeight).sheetAction("batch.export.options", canConfigure),
                                    enabled = canConfigure, insideMargin = EditorSettingsDefaults.RowPadding,
                                    onClick = hapticClick { command.send("export.options") })
                            }
                        }
                    }
                }
            }
        }
    }
}

// Miuix removes the clickable modifier on disabled preferences and icons.
// Preserve their accessible role and state while interactions are blocked.
private fun Modifier.sheetAction(tag: String, enabled: Boolean) = testTag(tag).semantics(mergeDescendants = true) {
    role = Role.Button
    if (!enabled) disabled()
}

@Composable
private fun SheetLink(label: String, tag: String, enabled: Boolean, onClick: () -> Unit) {
    val color = if (enabled) MiuixTheme.colorScheme.primary else MiuixTheme.colorScheme.disabledOnSurface
    Text(label, Modifier.sizeIn(minWidth = Touch, minHeight = Touch).testTag(tag)
        .clickable(enabled = enabled, role = Role.Button, onClick = hapticClick(onClick = onClick))
        .wrapContentSize(), color = color, fontSize = 14.sp, textAlign = TextAlign.Center)
}

/** Leave actions reachable even with many photos. Very short split-screen
 * windows or scaled text can scroll the buttons together with the content. */
@Composable
private fun SheetBody(footer: @Composable () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val scrollAll = maxHeight < 192.dp * LocalDensity.current.fontScale
        val scroll = Modifier.verticalScroll(rememberScrollState())
        Column(Modifier.fillMaxWidth().heightIn(max = (maxHeight - 12.dp).coerceAtLeast(Touch))
            .then(if (scrollAll) scroll else Modifier), verticalArrangement = Arrangement.spacedBy(Gap)) {
            val body = if (scrollAll) Modifier else Modifier.weight(1f, fill = false).then(scroll)
            Column(Modifier.fillMaxWidth().then(body), verticalArrangement = Arrangement.spacedBy(Gap), content = content)
            footer()
        }
    }
}

@Composable
private fun BatchSelection(photos: List<Map<*, *>>, strip: LazyListState, unified: Boolean, enabled: Boolean, command: UiCommand) {
    val spacing = EditorStripDefaults.Gap
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val width = ((maxWidth - spacing * 2) / 3).coerceIn(Touch, 96.dp)
        LazyRow(Modifier.fillMaxWidth().testTag("batch.selection"), state = strip,
            horizontalArrangement = Arrangement.spacedBy(spacing)) {
            itemsIndexed(photos, key = { _, item -> item.text("id") }) { index, item ->
                val id = item.text("id")
                val selected = item.flag("selected")
                val issue = item.text("result").takeIf { it == "失败" || it == "待核对" }
                val shape = MiuixCornerShape(PhotoGridRadius)
                val interaction = remember { MutableInteractionSource() }
                val toggle = hapticClick(toggleHaptic(selected)) { command.send("batch.toggle", "id" to id) }
                Column(Modifier.width(width).stockPress(interaction, StockPressKind.Watermark, enabled)
                    .toggleable(selected, interactionSource = interaction, indication = null, enabled = enabled,
                        role = Role.Checkbox, onValueChange = { toggle() })
                    .semantics {
                        contentDescription = "第 ${index + 1} 张照片，${item.text("title")}" +
                            if (issue == null) "" else "，导出结果$issue"
                    }
                    .testTag("batch.item.$id"), horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(shape)
                        .then(if (selected) Modifier.border(2.dp, MiuixTheme.colorScheme.primary, shape) else Modifier)) {
                        PhotoThumbnail(item.text("image"), Modifier.fillMaxSize(), cornerRadius = PhotoGridRadius, decodeEdge = 320)
                        Box(Modifier.align(Alignment.TopEnd).padding(5.dp).clearAndSetSemantics {}) {
                            Checkbox(if (selected) ToggleableState.On else ToggleableState.Off, onClick = null, enabled = enabled)
                        }
                    }
                    val caption = issue ?: when {
                        !selected -> "未选"
                        unified -> "第 ${index + 1} 张"
                        else -> item.text("styleTitle").ifBlank { "第 ${index + 1} 张" }
                    }
                    Text(caption,
                        modifier = Modifier.padding(top = 5.dp), maxLines = 1, overflow = TextOverflow.Ellipsis,
                        fontSize = 12.sp, fontWeight = FontWeight.Medium)
                }
            }
        }
    }
}

@Composable
private fun BatchPreview(snapshot: Map<*, *>, selected: List<Map<*, *>>, unified: Boolean, command: UiCommand) {
    val batch = snapshot.obj("batch")
    val id = batch.text("previewId")
    val index = selected.indexOfFirst { it.text("id") == id }
    val item = selected.getOrNull(index)
    val bytes = batch["previewBytes"] as? ByteArray
    val error = batch.text("previewError")
    val title = if (unified) batch.text("unifiedTitle") else item?.text("styleTitle").orEmpty()
    val styleId = if (unified) batch.text("unifiedId") else item?.text("styleId").orEmpty()
    val styleImage = styleRows(snapshot).firstOrNull { it.text("id") == styleId }?.text("image").orEmpty()
    // The bridge renders a bounded snapshot of the specific export, including
    // its own timestamp/GPS. Never show the previous photo under the new label.
    key(id, bytes != null) {
        val decoded by produceState<Result<ImageBitmap>?>(null) {
            if (bytes != null) value = withContext(Dispatchers.Default) {
                runCatching { requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size)).asImageBitmap() }
            }
        }
        Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(MiuixCornerShape(PhotoGridRadius))
            .testTag("batch.preview.image"), contentAlignment = Alignment.Center) {
            val image = decoded?.getOrNull()
            when {
                error.isNotBlank() -> SupportingText(error)
                decoded?.isFailure == true -> SupportingText("无法读取预览，请重新选择照片")
                image != null -> Image(image, title, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                else -> CircularProgressIndicator(Modifier.size(30.dp))
            }
        }
    }
    if (title.isNotBlank()) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Gap, Alignment.CenterHorizontally)) {
        if (styleImage.isNotBlank()) PhotoThumbnail(styleImage, Modifier.size(55.dp, 44.dp),
            contentScale = ContentScale.Fit, cornerRadius = 4.dp)
        Text(title, Modifier.weight(1f, fill = false), style = MiuixTheme.textStyles.body2)
    }
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center) {
        for (previous in listOf(true, false)) {
            val target = if (previous) index - 1 else index + 1
            val photo = selected.getOrNull(target)
            val active = photo != null && index >= 0
            IconButton(hapticClick(HapticFeedbackType.SegmentTick) {
                if (photo != null) command.send("batch.preview", "id" to photo.text("id"))
            }, enabled = active, modifier = Modifier.size(Touch)
                .sheetAction(if (previous) "batch.preview.previous" else "batch.preview.next", active)) {
                Icon(MiuixIcons.ChevronForward, if (previous) "上一张照片" else "下一张照片",
                    Modifier.size(22.dp).rotate(if (previous != rtl) 180f else 0f),
                    tint = if (active) MiuixTheme.colorScheme.onSurface else MiuixTheme.colorScheme.disabledOnSurface)
            }
            if (previous) Text("${index + 1} / ${selected.size}", Modifier.weight(1f, fill = false).padding(horizontal = 8.dp),
                textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun BatchRunning(batch: Map<*, *>, export: Map<*, *>, command: UiCommand) {
    val total = batch.integer("total").coerceAtLeast(0)
    val completed = batch.integer("completed").coerceIn(0, total)
    val failed = batch.integer("failed")
    val stopping = batch.flag("cancelled")
    val fraction = if (total > 0) completed.toFloat() / total else null
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState(), reverseScrolling = true)
        .testTag("batch.progress"), verticalArrangement = Arrangement.spacedBy(Gap)) {
        Row(Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
            verticalAlignment = Alignment.CenterVertically) {
            Text(if (total > 0) "第 ${minOf(total, completed + 1)} / $total 张" else "正在准备照片",
                Modifier.weight(1f), style = MiuixTheme.textStyles.body1)
            if (fraction != null) Text("${(fraction * 100).toInt()}%")
        }
        TransferProgress(fraction, "batch.progress.bar")
        SupportingText(if (stopping) "当前照片完成后停止" else exportStageLabel(export.text("stage")))
        if (failed > 0) SupportingText("失败 $failed 张")
        if (export.flag("highResolution")) SupportingText(HIGH_RESOLUTION_EXPORT_NOTICE)
        TransferActions(TransferAction(if (stopping) "正在停止" else "停止", "batch.cancel", "batch.cancel", !stopping),
            TransferAction("后台导出", "batch.background", "batch.background"), command)
    }
}

@Composable
private fun BatchResult(batch: Map<*, *>, items: List<Map<*, *>>, enabled: Boolean, command: UiCommand) {
    val failures = items.filter { it.text("result") == "失败" && it.flag("canRetry", true) }
    var details by rememberSaveable { mutableStateOf(false) }
    SheetBody(footer = {
        if (failures.isNotEmpty()) TransferActions(
            TransferAction("完成", "batch.finish", "batch.dismissExport"),
            TransferAction("重试失败照片", "batch.retry", "batch.export", enabled, mapOf("failedOnly" to true)), command)
        else TextButton("完成", hapticClick { command.send("batch.dismissExport") },
            Modifier.fillMaxWidth().testTag("batch.finish"), minHeight = Touch, colors = ButtonDefaults.textButtonColorsPrimary())
    }) {
        Text(batch.text("resultMessage"), Modifier.fillMaxWidth().testTag("batch.result")
            .semantics { liveRegion = LiveRegionMode.Polite }, style = MiuixTheme.textStyles.body1, textAlign = TextAlign.Center)
        if (failures.isNotEmpty()) {
            SheetLink(if (details) "收起失败详情" else "查看失败详情", "batch.failureDetails", true) { details = !details }
            if (details) for (photo in failures) {
                EditorSettingsCard(insideMargin = EditorSettingsDefaults.RowPadding) {
                    Text(photo.text("title"))
                    SupportingText(photo.text("failureReason").ifBlank { "导出未完成，请检查照片后重试" })
                }
            }
        }
    }
}
