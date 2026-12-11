package dev.starmark.starmark.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.findRootCoordinates
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalContext
import android.widget.Toast
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import top.yukonga.miuix.kmp.basic.*
import top.yukonga.miuix.kmp.blur.*
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.*
import top.yukonga.miuix.kmp.overlay.OverlayBottomSheet
import top.yukonga.miuix.kmp.overlay.OverlayDialog
import top.yukonga.miuix.kmp.theme.MiuixTheme

/** Native Miuix chrome; the measured, input-free editor slot is rendered by Flutter. */
@Composable
fun StarMarkShell(
    state: Map<*, *>,
    onCommand: (String, Map<String, Any?>) -> Unit,
    onCanvasBounds: (Rect?) -> Unit,
    onBackgroundColor: (Int) -> Unit,
    onCanvasMotion: (Float, Float, Boolean) -> Unit = { _, _, _ -> },
    onMaterialCapability: (Boolean) -> Unit = {},
    onCanvasClip: (Rect?, Float) -> Unit = { _, _ -> },
    onEditorViewport: (Rect, Rect, Float) -> Unit = { photo, _, _ -> onCanvasBounds(photo) },
) {
    StarMarkTheme(state.obj("settings")) {
        val supported = LocalStarMarkEffects.current.systemGlassSupported
        val materialCallback by rememberUpdatedState(onMaterialCapability)
        LaunchedEffect(supported) { materialCallback(supported) }
        val background = MiuixTheme.colorScheme.background
        SideEffect { onBackgroundColor(background.toArgb()) }
        var lastReadyState by remember { mutableStateOf(state) }
        SideEffect { if (state.flag("ready")) lastReadyState = state }
        val shellState = if (!state.flag("ready") && state.flag("busy"))
            lastReadyState + mapOf("busy" to true) else state
        ChromeOverlayHost {
            StartupReveal(state.flag("ready") && LocalUiFontReady.current, state.text("message")) {
                ShellContent(shellState, onCommand, onCanvasBounds, onCanvasMotion, onCanvasClip, onEditorViewport)
                AppUpdateDialog(state.obj("appUpdate"), state.flag("ready") && !state.flag("busy"), onCommand)
                PhotoExportProgress(state.obj("export"))
                PhotoExportDialog(state.obj("exportDialog"), onCommand)
                PrivacyCopyDialog(state.flag("privacyPrompt"), state.flag("privacyCustomScene"), onCommand)
                TemplateDiagnosticsDialog(state.obj("templateDiagnostics"), onCommand)
                ImportWorkflow(state.obj("import"), onCommand)
                SharedImportDialog(state.obj("shareImport"), onCommand)
                val operation = state.obj("operation")
                DeferredOperationProgress(operation.flag("active") && !state.obj("export").flag("active") && !state.obj("import").flag("active"),
                    operation.integer("id"), "operation.progress", operation.text("title", "正在处理…"), "请稍候…")
                DeferredOperationProgress(state.flag("busy") && !state.flag("ready") && !operation.flag("active") && !state.obj("import").flag("active"),
                    "photo", "photo.loading", "正在准备照片…", "正在读取照片和水印资源")
            }
        }
    }
}

private val destinations = listOf(
    FloatingNavEntry("home", "主页", MiuixIcons.Home),
    FloatingNavEntry("settings", "设置", ReferenceIcons.SettingsFilled),
)

@Composable
private fun ShellContent(state: Map<*, *>, command: UiCommand, onCanvasBounds: (Rect?) -> Unit, onCanvasMotion: (Float, Float, Boolean) -> Unit,
                         onCanvasClip: (Rect?, Float) -> Unit, onEditorViewport: (Rect, Rect, Float) -> Unit) {
    val page = state.text("page", "home")
    val busy = state.flag("busy") || state.obj("batch").flag("running")
    var panel by rememberSaveable { mutableStateOf<String?>(null) }
    var deletingDraftIds by remember { mutableStateOf<List<String>?>(null) }
    var deletingWatermarkIds by remember { mutableStateOf<List<String>?>(null) }
    // A draft restore temporarily replaces the home body with a loading view.
    // Keep pager selection above that body and all route transitions.
    val homeBannerPage = rememberSaveable { mutableIntStateOf(1) }
    fun changePanel(next: String?) {
        if (next != panel) command.send("interaction.cancel")
        panel = next
    }
    val context = LocalContext.current
    val activeToast = remember { arrayOfNulls<Toast>(1) }
    val routeStates = rememberSaveableStateHolder()
    val colors = MiuixTheme.colorScheme
    LaunchedEffect(page) { changePanel(null) }
    LaunchedEffect(state.longNumber("messageId")) {
        val message = state.text("message")
        if (message.isNotBlank()) {
            // Same system Toast entry point as MiMediaEditor h10.a / mg0.b.
            // HyperOS owns the toast shape, color, placement and lifetime.
            android.util.Log.i("StarMarkMessage", message)
            val concise = when {
                message.startsWith("已保存 ") && message.endsWith("到相册") -> "已保存到相册"
                message == "样式已保存到“自定义”" -> "水印已保存"
                else -> message.lineSequence().first().take(80)
            }
            activeToast[0]?.cancel()
            activeToast[0] = Toast.makeText(context, concise, Toast.LENGTH_SHORT).also { it.show() }
            command.send("message.clear")
        }
    }
    DisposableEffect(Unit) {
        onDispose { activeToast[0]?.cancel(); onCanvasBounds(null) }
    }
    BackHandler(enabled = panel != null || page != "home") {
        if (panel != null) changePanel(null) else command.send("navigate.back")
    }
    // One root dialog host survives route transitions; each route moves its own bars.
    Scaffold(Modifier.fillMaxSize(), containerColor = Color.Transparent, contentWindowInsets = WindowInsets(0, 0, 0, 0)) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val windowLayout = currentEditorWindow()
        val sideNavigation = windowLayout.sideNavigation
        val compact = maxHeight < 500.dp || sideNavigation
        val effects = LocalStarMarkEffects.current
        val reduceMotion = effects.reduceMotion
        val density = LocalDensity.current
        val startup by LocalStartupProgress.current
        val layoutDirection = LocalLayoutDirection.current
        val selectingDrafts = state.obj("draftSelection").flag("active")
        val trailingMetrics = if (sideNavigation) rootTrailingNavigationMetrics(destinations) else null
        val homeRailHeight = if (trailingMetrics == null) 0.dp else trailingMetrics.capsule.track.width.dp +
            trailingMetrics.bottomPadding + WindowInsets.safeDrawing.asPaddingValues().calculateBottomPadding()
        val shaderSupported = isRuntimeShaderSupported()
        val rootBackdropNeeded = backdropRecordingNeeded(effects.glass, effects.systemGlass, shaderSupported, false)
        // The top gradient and the cross-window menu can fall back locally even
        // while other chrome successfully uses the vendor glass implementation.
        val routeBackdropNeeded = backdropRecordingNeeded(effects.glass, effects.systemGlass, shaderSupported, true)
        val bottomMargin = navigationBottomMargin(WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().value).dp
        val navigationHeight = floatingNavigationMetrics(maxWidth.value, density.fontScale, destinations.size).height.dp + 8.dp + bottomMargin
        val safeRight = WindowInsets.safeDrawing.asPaddingValues().calculateRightPadding(layoutDirection)
        ReferencePageTransition(page, onCanvasMotion, trailingTabs = sideNavigation, primaryTabLayout = { tab, capsuleModifier, panes ->
            val actions = tab == "home" && selectingDrafts
            val rail = trailingMetrics?.takeUnless { actions }
            val rootBackdrop = rememberLayerBackdrop(onDraw = {
                val contentScope = this
                if (rail != null) {
                    clipRect(left = (size.width - (safeRight + rail.clearance + 52.dp).toPx()).coerceAtLeast(0f)) { contentScope.drawContent() }
                } else clipRect(top = (size.height - (navigationHeight + 52.dp).toPx()).coerceAtLeast(0f)) { contentScope.drawContent() }
            })
            Box(Modifier.fillMaxSize()) {
                // Only the primary panes feed this glass, including the exposed strip during a push or pop.
                Box(Modifier.fillMaxSize().then(if (rootBackdropNeeded) Modifier.layerBackdrop(rootBackdrop) else Modifier)) { panes() }
                CompositionLocalProvider(LocalChromeBackdrop provides rootBackdrop) {
                    val placement = Modifier.align(if (rail != null) AbsoluteAlignment.BottomRight else Alignment.BottomCenter)
                        .graphicsLayer { translationY = 24.dp.toPx() * (1f - startup) }
                    val selectTab: (String) -> Unit = { if (tab == page) command.send("navigate", "page" to it) }
                    if (rail != null) {
                        TrailingFloatingNavigation(destinations, tab, selectTab, enabled = !busy, metrics = rail,
                            modifier = placement, interactionEnabled = tab == page, capsuleModifier = capsuleModifier)
                    } else FloatingNavigation(destinations, tab, selectTab, enabled = !busy, modifier = placement,
                        interactionEnabled = tab == page, capsuleModifier = capsuleModifier, actionsVisible = actions,
                        actionContent = { interactive ->
                            val selection = state.obj("draftSelection")
                            DraftSelectionActions(interactive && !busy, selection.integer("selectedCount") > 0, selection.flag("allSelected"),
                                onCancel = { command.send("draft.selection.cancel") },
                                onToggleAll = { command.send("draft.selection.all", "selected" to !selection.flag("allSelected")) },
                                onDelete = { deletingDraftIds = state.rows("drafts").filter { it.flag("selected") }.map { it.text("id") } })
                        })
                }
            }
        }) { shown, offset ->
            routeStates.SaveableStateProvider(shown) {
            val current = shown == page
            val ownsCanvas = LocalOwnsPhotoCanvas.current
            val rootDestination = destinations.any { it.id == shown }
            val readingWidth = if (rootDestination && sideNavigation) Dp.Infinity else when (shown) {
                "settings", "experiments", "components", "licenses" -> 720.dp
                "home" -> 960.dp
                else -> Dp.Infinity
            }
            val guarded: UiCommand = { action, args -> if (current || (action == "adjust" && args["phase"] == "cancel")) command(action, args) }
            val trackHeaderScroll = when (shown) {
                "home" -> !compact
                "editor", "templateEditor" -> false
                else -> true
            }
            val barState = rememberTopAppBarState()
            val canCollapse = remember(trackHeaderScroll) { { trackHeaderScroll } }
            val scrollBehavior = if (shown == "home") {
                if (reduceMotion) rememberHomeHeaderScrollBehavior(barState, canCollapse, snap()) else rememberHomeHeaderScrollBehavior(barState, canCollapse)
            } else if (reduceMotion) MiuixScrollBehavior(barState, canCollapse, snap()) else MiuixScrollBehavior(barState, canCollapse)
            val title = when (shown) {
                "styles", "watermarks" -> "水印"
                "batch" -> "批量编辑"
                "settings" -> "设置"
                "experiments" -> "实验性功能"
                "components" -> "Miuix 组件"
                "licenses" -> "开放源代码许可"
                else -> "StarMark"
            }
            val templatePreviewBounds = remember { mutableStateOf<Rect?>(null) }
            val editorBatch = state.obj("batch")
            // Keep the drawer's motion when a compact editor selects the next photo and auto-closes.
            val trayReveal = if (shown == "editor" && editorBatch.flag("active")) rememberBatchTrayReveal(editorBatch.flag("expanded")) else null
            // The template header's feather extends into the fixed Flutter preview pane.
            val chromeBackdrop = if (shown == "templateEditor") {
                rememberTemplateHeaderBackdrop(routeBackdropNeeded && current, templatePreviewBounds, colors.background)
            } else rememberLayerBackdrop(onDraw = {
                if (shown == "editor" && effects.systemGlass) drawRect(colors.background)
                else drawContent()
            })
            CompositionLocalProvider(LocalChromeBackdrop provides chromeBackdrop,
                LocalRootNavigationRail provides null) {
                val tools = if (shown == "editor") rememberPhotoEditorTools(state.obj("photo").text("id")) else null
                val fold = if (tools != null) separatingEditorFold() else null
                val editorRail = sideNavigation && editorRailFitsFold(fold)
                if (tools != null && sideNavigation && fold == null) key(state.obj("photo").text("id")) {
                    FoldGalleryEditor(state, guarded, { if (current) changePanel(it) }, trayReveal, tools) { photo, surface, bias ->
                        val translation = Offset(-offset(), 0f)
                        if (ownsCanvas()) onEditorViewport(photo.translate(translation), surface.translate(translation), bias)
                    }
                } else {
                val reserveLane = rootDestination && shown != "home" && sideNavigation
                if (reserveLane) Box(Modifier.fillMaxSize().background(colors.background))
                Scaffold(
                    modifier = Modifier.fillMaxSize().then(if (reserveLane) Modifier.absolutePadding(right = safeRight + (trailingMetrics?.clearance ?: 0.dp)) else Modifier).scrollBoundaryHaptics { barState.heightOffset }.then(if (trackHeaderScroll) Modifier.nestedScroll(scrollBehavior.nestedScrollConnection) else Modifier),
                    containerColor = Color.Transparent,
                    topBar = {
                        Box(Modifier.graphicsLayer { translationY = -12.dp.toPx() * (1f - startup) }) {
                        ChromeTopBar(settingsPane = shown == "templateEditor") {
                            Box(Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
                                .wrapContentWidth().widthIn(max = readingWidth)) {
                            when (shown) {
                                "home" -> BrandTopBar(if (trackHeaderScroll) barState else null, compact = sideNavigation)
                                "editor" -> CameraEditorTopBar(state, guarded,
                                    sideHistory = editorRail && WindowInsets.ime.getBottom(density) == 0, feature = fold) {
                                    if (current) changePanel(it)
                                }
                                "templateEditor" -> TemplateEditorTopBar(state, guarded)
                                else -> ReferencePageHeader(title, scrollBehavior,
                                    compact = compact || shown == "components" || shown == "licenses",
                                    showBack = !rootDestination) { guarded.send("navigate.back") }
                            }
                            }
                        }
                        }
                    },
                    bottomBar = {
                        Column {
                            if (shown == "watermarks" || shown == "styles") {
                                WatermarkSelectionBar(state, guarded, if (shown == "styles") "styles.import" else "watermarks.import") { deletingWatermarkIds = it }
                            }
                        }
                    },
                ) { routeInsets ->
                    val topInset = routeInsets.calculateTopPadding()
                    // The ordinary editor paints to the window edge. Its floating tools
                    // own navigation safety; only header/side insets constrain its viewport.
                    val editorInsets = if (shown == "editor") PaddingValues(
                        start = routeInsets.calculateStartPadding(layoutDirection),
                        top = topInset,
                        end = routeInsets.calculateEndPadding(layoutDirection),
                    ) else routeInsets
                    val reserveBottomNavigation = rootDestination && (!sideNavigation || (shown == "home" && selectingDrafts))
                    val keyboardInset = if (shown == "licenses" || shown == "components")
                        WindowInsets.ime.asPaddingValues().calculateBottomPadding() else 0.dp
                    val scrollClearance = maxOf(if (reserveBottomNavigation) navigationHeight else 0.dp,
                        if (shown == "home") homeRailHeight else 0.dp, keyboardInset)
                    val pageInsets = if (scrollClearance > 0.dp) PaddingValues(
                        start = routeInsets.calculateStartPadding(layoutDirection),
                        top = routeInsets.calculateTopPadding(),
                        end = routeInsets.calculateEndPadding(layoutDirection),
                        bottom = maxOf(routeInsets.calculateBottomPadding(), scrollClearance),
                    ) else routeInsets
                    val pageBackground = when (shown) {
                        "templateEditor" -> Modifier // transparent window onto the sibling Flutter preview
                        "editor" -> Modifier.drawBehind {
                        // The photo host remains transparent below the toolbar, but the
                        // backdrop recorder needs the real background behind top controls.
                            drawRect(colors.background, size = androidx.compose.ui.geometry.Size(size.width, topInset.toPx().coerceAtMost(size.height)))
                        }
                        else -> Modifier.background(colors.background)
                    }
                    Box(Modifier.fillMaxSize().then(if (routeBackdropNeeded) Modifier.layerBackdrop(chromeBackdrop) else Modifier).then(pageBackground),
                        contentAlignment = Alignment.TopCenter) {
                        Box(Modifier.widthIn(max = readingWidth).fillMaxSize().then(if (shown == "editor") Modifier.padding(editorInsets).consumeWindowInsets(editorInsets) else Modifier)) {
                            when (shown) {
                                "templateEditor" -> key(state.obj("photo").text("id")) {
                                    TemplateEditorBody(state, guarded, { if (current) changePanel(it) }, routeInsets, { rect ->
                                        val local = rect?.translate(Offset(-offset(), 0f))
                                        templatePreviewBounds.value = local
                                        if (ownsCanvas()) onCanvasBounds(local)
                                    }, { rect, radius -> if (ownsCanvas()) onCanvasClip(rect?.translate(Offset(-offset(), 0f)), radius) })
                                }
                                "editor" -> key(state.obj("photo").text("id")) {
                                    CameraEditorBody(state, guarded, windowLayout.landscapeWorkspace, { if (current) changePanel(it) }, { photo, surface, bias ->
                                        val translation = Offset(-offset(), 0f)
                                        if (ownsCanvas()) onEditorViewport(photo.translate(translation), surface.translate(translation), bias)
                                    }, trailingTabs = editorRail, bodyInsets = editorInsets, trayReveal = trayReveal,
                                        feature = fold, tools = requireNotNull(tools))
                                }
                                "styles" -> Box(Modifier.fillMaxSize().testTag("screen.styles")) { WatermarkPickerPage(state, guarded, routeInsets) }
                                "watermarks" -> WatermarkPickerPage(state, guarded, routeInsets)
                                // This subtree is the header's source. Its own controls must
                                // only sample independent layers below them.
                                "batch" -> CompositionLocalProvider(LocalChromeBackdrop provides null) {
                                    BatchPage(state, guarded, routeInsets)
                                }
                                "settings" -> SettingsPage(state, guarded, pageInsets)
                                "experiments" -> ExperimentalSettingsPage(state, guarded, routeInsets)
                                "components" -> ComponentCatalog(pageInsets)
                                "licenses" -> LicensesPage(pageInsets, reduceMotion)
                                else -> HomePage(state, guarded, pageInsets, homeBannerPage, selectionInChrome = true, landscapeWorkspace = windowLayout.landscapeWorkspace)
                            }
                        }
                    }
                }
            }
        }
        }
        }
        BatchConfirmations(state, command)
        DraftDeleteDialog(deletingDraftIds, busy, onDismiss = { deletingDraftIds = null }) { ids ->
            deletingDraftIds = null
            command.send("draft.delete", "ids" to ids, "confirmed" to true)
        }
        LibraryDeleteDialog(deletingWatermarkIds, busy, "水印", "款自定义水印，已有照片与草稿将保留。", "watermark", onDismiss = { deletingWatermarkIds = null }) { ids ->
            deletingWatermarkIds = null
            command.send("watermark.delete", "ids" to ids, "confirmed" to true)
        }
        val active = panel
        var lastPanel by remember { mutableStateOf<String?>(null) }
        val currentPanel by rememberUpdatedState(active)
        val focus = LocalFocusManager.current
        LaunchedEffect(active) {
            focus.clearFocus()
            if (active != null && active != "saveStyle") lastPanel = active
        }
        SaveStyleDialog(show = active == "saveStyle", busy = busy, onDismiss = { changePanel(null) }) { titleValue ->
            command.send("style.save", "title" to titleValue)
            changePanel(null)
        }
        val sheetPanel = active?.takeUnless { it == "saveStyle" }
        ChromeBottomSheet(
            show = sheetPanel != null, title = panelTitle(sheetPanel ?: lastPanel, state.obj("native").flag("enabled")),
            onDismissRequest = { changePanel(null) },
            endAction = { TextButton("关闭", { changePanel(null) }, modifier = Modifier.testTag("editor.panel.close")) },
        ) {
            val offset = with(LocalDensity.current) { StockPanelOffsetDp.dp.roundToPx() }
            AnimatedContent(
                targetState = sheetPanel ?: lastPanel,
                modifier = Modifier.fillMaxWidth(),
                contentAlignment = Alignment.TopStart,
                transitionSpec = {
                    val enter = if (reduceMotion) 0 else StockPanelEnterMillis
                    val exit = if (reduceMotion) 0 else StockPanelExitMillis
                    val easing = Easing { stockEaseOutCubic(it) }
                    ((slideInHorizontally(tween(enter, easing = easing)) { if (reduceMotion) 0 else offset } + fadeIn(tween(enter, easing = easing))) togetherWith
                        (slideOutHorizontally(tween(exit, easing = easing)) { if (reduceMotion) 0 else -offset } + fadeOut(tween(exit, easing = easing)))).using(if (reduceMotion) null else SizeTransform(clip = true))
                }, label = "mediaEditorPanel",
            ) { shown ->
                val isCurrent = shown == active
                val guarded: UiCommand = { action, args ->
                    if (shown == currentPanel || (action == "adjust" && args["phase"] == "cancel")) command(action, args)
                }
                val panelModifier = Modifier.fillMaxWidth().heightIn(max = maxHeight * .72f)
                val input = if (isCurrent) Modifier.testTag("editor.panel.${shown ?: "closed"}") else Modifier.clearAndSetSemantics {}.focusProperties { canFocus = false }.pointerInput(Unit) {
                    awaitPointerEventScope { while (true) { awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() } } }
                }
                val close: () -> Unit = { if (shown == currentPanel) changePanel(null) }
                if (state.usesPresetModelPicker(shown)) {
                    PresetModelPicker(state, guarded, close, modifier = panelModifier.then(input), active = isCurrent)
                } else Column(panelModifier.verticalScroll(rememberScrollState()).imePadding().then(input),
                    verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (shown != null) EditorPanel(shown, state, guarded, { if (shown == currentPanel) changePanel(it) }, close)
                }
            }
        }
    }
}

}

@Composable
internal fun EditorCanvas(
    state: Map<*, *>, modifier: Modifier, foldAlignment: FoldPhotoAlignment?, onViewport: (Rect, Rect, Float) -> Unit,
    trayInset: Dp = 0.dp,
) {
    val layout = state.obj("layout")
    val photo = state.obj("photo")
    val width = layout.number("width", photo.number("width", 1f)).coerceAtLeast(1f)
    val height = layout.number("height", photo.number("height", 1f)).coerceAtLeast(1f)
    val padding = 8.dp
    Column(modifier.padding(vertical = padding), horizontalAlignment = Alignment.CenterHorizontally) {
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            val ratio = width / height
            fun viewportAt(h: Dp) = foldAlignment?.viewport(maxWidth.value, h.value, padding.value)
                ?: EditorPhotoViewport(EditorPaneBounds(0f, 0f, maxWidth.value, h.value))
            // The Flutter texture keeps this size. Only the photo's presentation follows the drawer.
            val area = viewportAt(maxHeight).bounds
            val viewport = viewportAt((maxHeight - trayInset).coerceAtLeast(0.dp))
            val photo = viewport.fit(ratio)
            Box(Modifier.align(AbsoluteAlignment.TopLeft).inEditorPane(area), contentAlignment = AbsoluteAlignment.TopLeft) {
                Box(Modifier.inEditorPane(photo, area).testTag("editor.canvas").onGloballyPositioned { slot ->
                    val surface = slot.parentLayoutCoordinates ?: return@onGloballyPositioned
                    val root = slot.findRootCoordinates()
                    onViewport(root.localBoundingBoxOf(slot, clipBounds = false),
                        root.localBoundingBoxOf(surface, clipBounds = false), viewport.horizontalBias)
                })
            }
        }
    }
}

private fun panelTitle(id: String?, native: Boolean): String = when (id) {
    "styles" -> "选择水印样式"
    "content" -> "水印内容"
    "fonts" -> "水印字体"
    "position" -> "位置与外观"
    "border" -> if (native) "原厂水印布局" else "边框与背景"
    "color" -> "文字颜色"
    "models" -> "预设型号"
    "history" -> "编辑历史"
    else -> "编辑照片"
}

@Composable
private fun SaveStyleDialog(show: Boolean, busy: Boolean, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    ChromeDialog(show = show, title = "保存为自定义样式", onDismissRequest = onDismiss) {
        var title by rememberSaveable { mutableStateOf("") }
        Column(Modifier.imePadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            HalfWidthTextInput {
                TextField(title, { title = it.take(40) }, colors = glassTextFieldColors(), label = "样式名称", singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag("style.save.title").semantics { contentDescription = "样式名称（最多 40 字符）" })
            }
            MainButton("保存", "style.save.confirm", !busy && title.isNotBlank()) { onSave(title.trim()) }
        }
    }
}
