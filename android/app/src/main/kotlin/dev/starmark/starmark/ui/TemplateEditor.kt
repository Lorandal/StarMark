package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.sp
import top.yukonga.miuix.kmp.basic.*
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.*
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun TemplateEditorTopBar(state: Map<*, *>, command: UiCommand) {
    val enabled = state.flag("ready") && state.editable()
    val history = state.obj("history")
    val saveWidth = (34f * LocalDensity.current.fontScale + 34f).dp
    BoxWithConstraints(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 10.dp)) {
        val titleInset = saveWidth + 48.dp + 8.dp
        val titleMaxWidth = maxWidth - titleInset * 2
        val separateTitle = titleMaxWidth < with(LocalDensity.current) { 54.sp.toDp() }
        val title: @Composable (Modifier) -> Unit = { modifier ->
            Text(state.obj("template").text("title"), modifier.testTag("template.title").semantics { heading() },
                fontSize = 18.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.fillMaxWidth().heightIn(min = 56.dp).testTag("template.toolbar")) {
                Box(Modifier.align(Alignment.CenterStart)) {
                    CameraGlassButton("取消编辑", "navigation.back", enabled, onClick = { command.send("navigate.back") }) {
                        Icon(ReferenceIcons.Back, null, Modifier.size(28.dp))
                    }
                }
                Row(Modifier.align(Alignment.CenterEnd), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    CameraGlassButton("保存", "template.save", enabled, width = saveWidth, onClick = { command.send("template.save") }) {
                        Text("保存", fontSize = 17.sp, maxLines = 1)
                    }
                    MorphingMoreMenu(listOfNotNull(
                        MorphMenuEntry("history.undo", "撤销", MiuixIcons.Undo, history.flag("canUndo"), tag = "history.undo"),
                        MorphMenuEntry("history.redo", "重做", MiuixIcons.Redo, history.flag("canRedo"), tag = "history.redo"),
                        MorphMenuEntry("template.favorite", if (state.obj("template").flag("favorite")) "取消收藏" else "收藏水印"),
                        if (state.obj("template").flag("hasDiagnostics")) MorphMenuEntry("style.describe", "兼容性") else null,
                        MorphMenuEntry("template.reset", "恢复默认", MiuixIcons.Refresh, tag = "template.reset"),
                        MorphMenuEntry("navigate.back", "取消编辑", MiuixIcons.Close),
                    ), onAction = { command.send(it) }, enabled = enabled, modifier = Modifier.size(48.dp), tag = "template.actions")
                }
                if (!separateTitle) title(Modifier.align(Alignment.Center).widthIn(max = titleMaxWidth))
            }
            if (separateTitle) title(Modifier.padding(horizontal = 12.dp, vertical = 4.dp))
        }
    }
}

@Composable
internal fun TemplateDiagnosticsDialog(report: Map<*, *>, command: UiCommand) {
    var last by remember { mutableStateOf<Map<*, *>>(emptyMap<Any, Any>()) }
    if (report.isNotEmpty()) SideEffect { last = report }
    val data = if (report.isNotEmpty()) report else last
    val dismiss = { command.send("style.describe.dismiss") }
    ChromeDialog(report.isNotEmpty(), title = "模板兼容性", onDismissRequest = dismiss) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(data.text("title"), style = MiuixTheme.textStyles.body1)
                for (item in data.rows("items")) {
                    Text(item.text("message"), style = MiuixTheme.textStyles.body1)
                    val detail = listOf(item.text("code"), item.text("capability"), item.text("path")).filter { it.isNotEmpty() }
                    if (detail.isNotEmpty()) SupportingText(detail.joinToString(" · "))
                }
                if (data.flag("preserve")) SupportingText("已保留原包，可在水印库长按此模板导出")
            }
            MainButton("完成", "template.diagnostics.close", onClick = dismiss)
        }
    }
}

/** The live Flutter preview stays in its own pane while the settings scroll. */
@Composable
internal fun TemplateEditorBody(state: Map<*, *>, command: UiCommand, open: (String) -> Unit, insets: PaddingValues,
    bounds: (Rect?) -> Unit, clip: (Rect?, Float) -> Unit) {
    val density = LocalDensity.current
    val radius = with(density) { TemplatePreviewRadius.toPx() }
    var viewport by remember { mutableStateOf<Rect?>(null) }
    val currentBounds by rememberUpdatedState(bounds)
    val currentClip by rememberUpdatedState(clip)
    SideEffect { currentClip(viewport, radius) }
    DisposableEffect(Unit) { onDispose { currentBounds(null); currentClip(null, 0f) } }
    val layout = state.obj("layout")
    val photo = state.obj("photo")
    val ratio = layout.number("width", photo.number("width", 1f)).coerceAtLeast(1f) / layout.number("height", photo.number("height", 1f)).coerceAtLeast(1f)
    val direction = LocalLayoutDirection.current
    val window = LocalWindowInfo.current.containerSize
    val feature = separatingEditorFold()
    var origin by remember { mutableStateOf(Offset.Zero) }
    val sidesAndTop = PaddingValues(start = insets.calculateStartPadding(direction), top = insets.calculateTopPadding(),
        end = insets.calculateEndPadding(direction))
    Box(Modifier.fillMaxSize().testTag("screen.templateEditor")
        .padding(sidesAndTop).consumeWindowInsets(sidesAndTop)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).imePadding()) {
        BoxWithConstraints(Modifier.fillMaxSize()
            .then(if (feature == null) Modifier else Modifier.onGloballyPositioned { origin = it.positionInWindow() }),
            contentAlignment = AbsoluteAlignment.TopLeft) {
            val panes = templateEditorPaneLayout(maxWidth.value, maxHeight.value, window.width > window.height,
                feature?.relativeTo(origin, density), direction == LayoutDirection.Rtl)
            val margin = minOf(12.dp, panes.preview.height.dp / 8f, panes.preview.width.dp / 8f)
            BoxWithConstraints(Modifier.inEditorPane(panes.preview)
                .onGloballyPositioned { viewport = it.findRootCoordinates().localBoundingBoxOf(it, clipBounds = true) }
                .padding(margin), contentAlignment = Alignment.Center) {
                val width = minOf(maxWidth, 240.dp, minOf(maxHeight, 240.dp) * ratio)
                Box(Modifier.size(width, width / ratio).testTag("template.preview")
                    .semantics { contentDescription = "水印预览图"; role = Role.Image }
                    .onGloballyPositioned {
                        currentBounds(it.findRootCoordinates().localBoundingBoxOf(it, clipBounds = false))
                        currentClip(viewport, radius)
                    })
            }
            Column(Modifier.inEditorPane(panes.controls).testTag("template.settings").verticalScroll(rememberScrollState())
                .padding(start = 12.dp, top = 12.dp, end = 12.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (state.obj("staruw").flag("enabled")) {
                    StaruwControlsPanel(state, command)
                } else {
                    PositionPanel(state, command, open, {})
                    if (state.obj("native").flag("enabled")) NativeLayoutPanel(state, command, showLayouts = false)
                    EditorSettingsSection("内容与签名", Modifier.testTag("template.content")) {
                        ContentPanel(state, command, open, {})
                    }
                    EditorSettingsSection("字体") { ImportedFontPicker(state, command) }
                }
                Spacer(Modifier.windowInsetsBottomHeight(WindowInsets.navigationBars))
            }
        }
    }
}
