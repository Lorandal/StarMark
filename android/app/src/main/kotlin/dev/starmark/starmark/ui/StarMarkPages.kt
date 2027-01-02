package dev.starmark.starmark.ui

import dev.starmark.starmark.media.PortableGlassRecipe
import dev.starmark.starmark.ui.g2.SwitchPreference

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.updateTransition
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.yukonga.miuix.kmp.basic.*
import top.yukonga.miuix.kmp.preference.*
import top.yukonga.miuix.kmp.theme.MiuixTheme
import dev.starmark.starmark.BuildConfig
import java.util.zip.GZIPInputStream

@Composable
internal fun HomePage(state: Map<*, *>, command: UiCommand, chromeInsets: PaddingValues = PaddingValues(), bannerPage: MutableIntState = rememberSaveable { mutableIntStateOf(1) }, selectionInChrome: Boolean = false, landscapeWorkspace: Boolean = currentEditorWindow().landscapeWorkspace) {
    val busy = state.flag("busy")
    val drafts = state.rows("drafts")
    val selection = state.obj("draftSelection")
    val selecting = selection.flag("active")
    var deletingIds by remember { mutableStateOf<List<String>?>(null) }
    BackHandler(enabled = selecting && state.text("page", "home") == "home") { command.send("draft.selection.cancel") }
    val list = rememberLazyListState()
    val padding = PaddingValues(top = 12.dp, bottom = 24.dp).withChromeInsets(chromeInsets)
    val railInsets = rootRailListInsets(list, padding.calculateBottomPadding(), drafts.size)
    LazyColumn(Modifier.fillMaxSize().testTag("screen.home"), state = list,
        contentPadding = padding.withChromeInsets(railInsets), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item(key = "home-banners") { HomeBannerCarousel(state, command, bannerPage, landscapeWorkspace) }
        item {
            Card(Modifier.fillMaxWidth().padding(horizontal = 12.dp), cornerRadius = 20.dp) {
                ArrowPreference("水印样式", modifier = Modifier.testTag("home.styles"), onClick = { command.send("navigate", "page" to "styles") }, enabled = !busy)
            }
        }
        item {
            Row(Modifier.fillMaxWidth()
                .heightIn(min = 48.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                val heading = when {
                    drafts.isEmpty() -> "暂无草稿"
                    selecting && selectionInChrome -> "已选择 ${selection.integer("selectedCount")} 项"
                    else -> "最近草稿"
                }
                SmallTitle(heading, Modifier.weight(1f), insideMargin = PaddingValues(horizontal = 16.dp, vertical = 8.dp))
                if (selecting && !selectionInChrome) TextButton("取消", hapticClick { command.send("draft.selection.cancel") }, enabled = !busy, modifier = Modifier.testTag("draft.selection.cancel"), insideMargin = PaddingValues(horizontal = 8.dp, vertical = 8.dp))
                if (drafts.isNotEmpty() && !selectionInChrome) {
                    IconButton(hapticClick(toggleHaptic(selection.flag("allSelected"))) { command.send("draft.selection.all", "selected" to !selection.flag("allSelected")) }, enabled = !busy, modifier = Modifier.size(48.dp).testTag("draft.selection.all")) {
                        Icon(StarMarkIcons.SelectAll, if (selection.flag("allSelected")) "取消全选草稿" else "全选草稿", Modifier.size(22.dp))
                    }
                    if (!selectionInChrome) IconButton(hapticClick { deletingIds = drafts.filter { it.flag("selected") }.map { it.text("id") } }, enabled = !busy && selection.integer("selectedCount") > 0, modifier = Modifier.size(48.dp).testTag("draft.delete")) {
                        Icon(StarMarkIcons.Delete, "删除选中的草稿", Modifier.size(22.dp), tint = if (selection.integer("selectedCount") > 0) MiuixTheme.colorScheme.onSurface else MiuixTheme.colorScheme.onSurface.copy(alpha = .3f))
                    }
                }
            }
        }
        items(drafts, key = { it.text("id") }) { draft ->
            val interaction = remember(draft.text("id")) { MutableInteractionSource() }
            val updated = draft.text("updated")
            val timestamp = remember(updated) { homeDraftTimestamp(updated) }
            Card(
                Modifier.fillMaxWidth().padding(horizontal = 12.dp).clip(MiuixCornerShape(20.dp)).stockPress(interaction, StockPressKind.Row, !busy),
                cornerRadius = 20.dp,
            ) {
                Row(Modifier.fillMaxWidth()
                    .combinedClickable(interactionSource = interaction, indication = null, enabled = !busy, role = Role.Button,
                        onLongClickLabel = "选择草稿", onLongClick = { command.send("draft.selection.begin", "id" to draft.text("id")) },
                        onClick = hapticClick(toggleHaptic(draft.flag("selected")), feedbackEnabled = selecting) { command.send(if (selecting) "draft.selection.toggle" else "draft.restore", "id" to draft.text("id")) })
                    .testTag("draft.${draft.text("id")}").padding(horizontal = 16.dp, vertical = 12.dp).heightIn(min = 60.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    PhotoThumbnail(draft.text("image"), Modifier.size(60.dp), draft.text("title"), cornerRadius = 12.dp, decodeEdge = 256)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Text(draft.text("title", "照片草稿"), maxLines = 2, overflow = TextOverflow.Ellipsis)
                        if (timestamp.isNotEmpty()) Text(timestamp, fontSize = 12.sp,
                            color = MiuixTheme.colorScheme.onSurfaceVariantSummary, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.testTag("draft.time.${draft.text("id")}"))
                    }
                    if (selecting) Checkbox(if (draft.flag("selected")) ToggleableState.On else ToggleableState.Off,
                        { command.send("draft.selection.toggle", "id" to draft.text("id")) }, enabled = !busy,
                        modifier = Modifier.testTag("draft.selected.${draft.text("id")}").semantics { contentDescription = "选择${draft.text("title", "照片草稿")}" })
                }
            }
        }
    }
    DraftDeleteDialog(deletingIds, busy, onDismiss = { deletingIds = null }) { ids ->
        deletingIds = null
        command.send("draft.delete", "ids" to ids, "confirmed" to true)
    }
}

@Composable
internal fun StylesPage(state: Map<*, *>, command: UiCommand) {
    var query by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var expanded by remember { mutableStateOf(false) }
    val busy = state.flag("busy")
    val rows = state.rows("styles").filter { row ->
        row.text("title").contains(query, ignoreCase = true) && when (filter) {
            1 -> row.flag("native")
            2 -> row.text("mode") == "overlay"
            3 -> row.text("mode") == "frame"
            4 -> row.flag("custom")
            else -> true
        }
    }
    PullToRefresh(isRefreshing = busy, onRefresh = { if (!busy) command.send("styles.refresh") }, modifier = Modifier.fillMaxSize().testTag("screen.styles"), refreshTexts = listOf("下拉刷新", "松开刷新", "正在刷新…", "刷新完成")) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item {
                SearchBar(
                    inputField = { InputField(query, { query = it }, { expanded = false }, expanded, { expanded = it }, label = "搜索样式", modifier = Modifier.testTag("styles.search")) },
                    expanded = expanded, onExpandedChange = { expanded = it },
                ) { SupportingText("按名称查找本地样式", Modifier.padding(horizontal = 16.dp)) }
            }
            item { TabRow(listOf("全部", "原厂", "叠加", "边框", "自定义"), filter, hapticSelection(filter) { filter = it }, Modifier.testTag("styles.filter")) }
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton("导入完整 ZIP", hapticClick { command.send("style.import") }, Modifier.weight(1f).testTag("styles.import"), enabled = !busy)
                    TextButton("刷新样式", hapticClick { command.send("styles.refresh") }, Modifier.weight(1f).testTag("styles.refresh"), enabled = !busy)
                }
            }
            if (rows.isEmpty()) item { EmptyState("没有找到样式", if (query.isNotBlank()) "试试其他名称，或切换分类。" else "导入完整 ZIP 样式包后即可在这里使用。") }
            items(rows, key = { it.text("id") }) { row ->
                StyleCard(row, busy, command)
            }
        }
    }
}

@Composable
internal fun SettingsPage(state: Map<*, *>, command: UiCommand, chromeInsets: PaddingValues = PaddingValues()) {
    val settings = state.obj("settings")
    val appUpdate = state.obj("appUpdate")
    val vendorBlurAvailable = LocalVendorBlurAvailable.current
    val xiaomiFilterSupported = remember(vendorBlurAvailable) { vendorBlurAvailable() }
    val themes = listOf("system", "light", "dark")
    var askDetails by remember { mutableStateOf(false) }
    var showDetails by rememberSaveable { mutableStateOf(false) }
    val versionInteraction = remember { MutableInteractionSource() }
    val list = rememberLazyListState()
    val padding = PaddingValues(EditorSettingsDefaults.PageInset).withChromeInsets(chromeInsets)
    val railInsets = rootRailListInsets(list, padding.calculateBottomPadding(), showDetails)
    val row = Modifier.heightIn(min = EditorSettingsDefaults.RowMinHeight)
    LazyColumn(Modifier.fillMaxSize().testTag("screen.settings"), state = list,
        contentPadding = padding.withChromeInsets(railInsets), verticalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
        item(key = "appearance") {
            EditorSettingsSection("外观") {
                EditorSettingsCard {
                    ChromeDropdownPreference(listOf("跟随系统", "浅色", "深色"),
                        themes.indexOf(settings.text("theme", "system")).coerceAtLeast(0), "应用主题",
                        modifier = row.testTag("settings.theme"), insideMargin = EditorSettingsDefaults.RowPadding,
                        onSelectedIndexChange = { command.send("settings.update", "patch" to mapOf("theme" to themes[it])) })
                    val effects = LocalStarMarkEffects.current
                    val modes = glassModeChoices(effects.systemGlassSupported)
                    // Keep an explicit preference selected even while its rendering backend falls back.
                    val preferredMode = modes.firstOrNull { it.id == settings["glassMode"] } ?: effects.mode
                    ChromeDropdownPreference(modes.map { it.title }, modes.indexOf(preferredMode).coerceAtLeast(0), "柔光效果",
                        modifier = row.testTag("settings.glass"), insideMargin = EditorSettingsDefaults.RowPadding,
                        onSelectedIndexChange = { command.send("settings.update", "patch" to mapOf("glassMode" to modes[it].id)) })
                    SwitchPreference(settings.flag("reduceMotion"), { command.send("settings.update", "patch" to mapOf("reduceMotion" to it)) },
                        "减弱动态效果", modifier = Modifier.testTag("settings.reduceMotion"))
                    if (xiaomiFilterSupported) {
                        SwitchPreference(settings.flag("xiaomiImageBlur", true), { command.send("settings.update", "patch" to mapOf("xiaomiImageBlur" to it)) },
                            "小米水印模糊", modifier = Modifier.testTag("settings.xiaomiImageBlur"))
                    }
                }
            }
        }
        item(key = "export") {
            EditorSettingsCard {
                SwitchPreference(settings.flag("staticPhotoExport"),
                    { command.send("settings.update", "patch" to mapOf("staticPhotoExport" to it)) },
                    "将动态照片导出为静态照片",
                    modifier = Modifier.testTag("settings.staticPhotoExport"))
            }
        }
        item(key = "experiments") {
            EditorSettingsCard {
                ResourceDownloadPreference(state, command)
                ArrowPreference("实验性功能", modifier = row.testTag("settings.experiments"), insideMargin = EditorSettingsDefaults.RowPadding,
                    onClick = { command.send("navigate", "page" to "experiments") })
            }
        }
        item(key = "about") {
            EditorSettingsSection("关于") {
                EditorSettingsCard {
                    BasicComponent(title = buildTitle(BuildConfig.BUILD_CHANNEL, BuildConfig.VERSION_NAME),
                        summary = buildDetails(BuildConfig.BUILD_CHANNEL, BuildConfig.SOURCE_SHA256, BuildConfig.BUILD_TIMESTAMP),
                        insideMargin = EditorSettingsDefaults.DetailedRowPadding,
                        modifier = row.testTag("settings.version").combinedClickable(interactionSource = versionInteraction, indication = null,
                            role = Role.Button, onLongClickLabel = "查看软件许可和组件详情", onLongClick = { askDetails = true }, onClick = {}))
                    val hasTask = appUpdate.text("phase").isNotEmpty()
                    ArrowPreference("检查更新", summary = updateStatus(appUpdate),
                        enabled = (hasTask || !appUpdate.flag("checking")) && !state.flag("busy"), insideMargin = EditorSettingsDefaults.RowPadding,
                        modifier = row.testTag("settings.checkUpdate"),
                        onClick = hapticClick { command.send(if (hasTask) "update.show" else "settings.checkUpdate") })
                    if (showDetails) {
                        ArrowPreference("Miuix 组件", modifier = row.testTag("settings.components"), insideMargin = EditorSettingsDefaults.RowPadding,
                            onClick = { command.send("navigate", "page" to "components") })
                        ArrowPreference("软件许可", modifier = row.testTag("settings.licenses"), insideMargin = EditorSettingsDefaults.RowPadding,
                            onClick = { command.send("navigate", "page" to "licenses") })
                    }
                }
            }
        }
    }
    ChromeDialog(show = askDetails, title = "是否查看软件许可和组件详情", onDismissRequest = { askDetails = false }) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            TextButton("是", hapticClick { showDetails = true; askDetails = false }, Modifier.weight(1f).testTag("settings.details.yes"))
            TextButton("否", hapticClick { showDetails = false; askDetails = false }, Modifier.weight(1f).testTag("settings.details.no"), colors = ButtonDefaults.textButtonColorsPrimary())
        }
    }
}

@Composable
internal fun AppUpdateDialog(appUpdate: Map<*, *>, ready: Boolean, command: UiCommand) {
    val available = appUpdate.flag("available")
    var lastOffer by remember { mutableStateOf(appUpdate) }
    if (available) SideEffect { lastOffer = appUpdate }
    val offer = if (available) appUpdate else lastOffer
    val phase = offer.text("phase")
    ChromeDialog(show = ready && available, modifier = Modifier.testTag("settings.update.dialog"),
        title = updateTitle(phase), summary = if (phase.isEmpty()) "检测到最新版本（${offer.text("versionName")}），是否更新？" else null,
        onDismissRequest = {
            command.send(when (phase) {
                "" -> "settings.dismissUpdate"
                "downloading" -> "update.background"
                else -> "update.hide"
            })
        }) {
        if (phase.isNotEmpty()) {
            UpdateTaskContent(offer, command)
            return@ChromeDialog
        }
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            val notes = offer.text("releaseNotes")
            if (notes.isNotBlank()) {
                Text("更新日志", style = MiuixTheme.textStyles.body1, fontWeight = FontWeight.Medium)
                key(offer.text("versionName")) {
                    Text(notes, modifier = Modifier.fillMaxWidth().weight(1f, fill = false)
                        .heightIn(max = 240.dp).verticalScroll(rememberScrollState()).testTag("settings.update.notes"),
                        style = MiuixTheme.textStyles.body2)
                }
            }
            TransferActions(
                TransferAction("取消", "settings.update.cancel", "settings.dismissUpdate"),
                TransferAction("立即下载", "settings.update.confirm", "settings.openUpdate", !offer.flag("opening")),
                command,
            )
        }
    }
}

@Composable
internal fun ExperimentalSettingsPage(state: Map<*, *>, command: UiCommand, chromeInsets: PaddingValues = PaddingValues()) {
    LazyColumn(Modifier.fillMaxSize().testTag("screen.experiments"), contentPadding = PaddingValues(EditorSettingsDefaults.PageInset).withChromeInsets(chromeInsets),
        verticalArrangement = Arrangement.spacedBy(EditorSettingsDefaults.GroupSpacing)) {
        item {
            EditorSettingsCard {
                if ((LocalStarMarkEffects.current.systemGlassSupported || PortableGlassRecipe.supported(android.os.Build.VERSION.SDK_INT))) {
                    SwitchPreference(state.obj("settings").flag("glassWatermark"),
                        { command.send("settings.update", "patch" to mapOf("glassWatermark" to it)) },
                        "柔光玻璃水印", modifier = Modifier.testTag("settings.glassWatermark"))
                }
                SwitchPreference(state.obj("settings").flag("autoRemoveWatermark"),
                    { command.send("settings.update", "patch" to mapOf("autoRemoveWatermark" to it)) },
                    "自动移除小米手机默认水印",
                    modifier = Modifier.testTag("settings.autoRemoveWatermark"))
                SwitchPreference(state.obj("settings").flag("replaceDefaultParameterIcon"),
                    { command.send("settings.update", "patch" to mapOf("replaceDefaultParameterIcon" to it)) },
                    "统一替换默认参数图标", summary = "关闭后恢复各水印的设置",
                    enabled = !state.flag("busy"), modifier = Modifier.testTag("settings.replaceDefaultParameterIcon"))
            }
        }
        if (state.obj("settings").flag("replaceDefaultParameterIcon")) item(key = "parameterIcons") {
            EditorSettingsSection("款式") {
                ParameterIconSettingsCard(state, command)
            }
        }
    }
}

@Composable
internal fun LicensesPage(chromeInsets: PaddingValues = PaddingValues(), reduceMotion: Boolean = false) {
    val context = LocalContext.current
    var query by rememberSaveable { mutableStateOf("") }
    var expanded by rememberSaveable { mutableStateOf<String?>(null) }
    val notices by produceState(LicenseNoticeCache.peek()) {
        value = withContext(Dispatchers.IO) {
          LicenseNoticeCache.load {
            val flutter = runCatching {
                val raw = context.assets.open("flutter_assets/NOTICES.Z").use { input -> GZIPInputStream(input).bufferedReader().use { it.readNoticeText() } }
                parseFlutterLicenseNotices(raw)
            }.getOrDefault(emptyList())
            val fonts = listOf("Noto Sans" to "NotoSans-LICENSE.txt", "Source Han Sans" to "SourceHanSans-LICENSE.txt").mapNotNull { (title, file) ->
                runCatching { LicenseNotice(title, context.assets.open("flutter_assets/assets/fonts/$file").bufferedReader().use { it.readText() }) }.getOrNull()
            }
            val starMark = context.assets.open("flutter_assets/assets/licenses/StarMark-LICENSE.txt").bufferedReader().use { it.readText() }
            val miSans = context.assets.open("flutter_assets/assets/licenses/MiSans-LICENSE.txt").bufferedReader().use { it.readText() }
            val haze = context.assets.open("flutter_assets/assets/licenses/haze-LICENSE.txt").bufferedReader().use { it.readText() }
            val miuix = context.assets.open("flutter_assets/assets/licenses/miuix-LICENSE.txt").bufferedReader().use { it.readText() }
            val media3 = context.assets.open("flutter_assets/assets/licenses/androidx-media3-LICENSE.txt").bufferedReader().use { it.readText() }
            val mozjpeg = context.assets.open("flutter_assets/assets/licenses/mozjpeg-LICENSE.txt").bufferedReader().use { it.readText() }
            groupLicenseNotices(listOf(
                LicenseNotice("StarMark · MITNC-1.1", starMark),
                LicenseNotice("MiSans · 小米", "星拓优先使用系统提供的 MiSans 字体，也可从小米官网下载。\n" +
                    "https://hyperos.mi.com/font/zh/download/\n\n" +
                    "Copyright © 2020-2025 Beijing Xiaomi Mobile Software Co.,Ltd. All Rights Reserved.\n\n$miSans"),
                LicenseNotice("Miuix · compose-miuix-ui", "Copyright compose-miuix-ui contributors\n\n$miuix"),
                LicenseNotice("Haze 2.1.0 · Christopher Banes and contributors", haze), LicenseNotice("AndroidX Media3 · Google", media3), LicenseNotice("mozjpeg · Mozilla / libjpeg-turbo / IJG", mozjpeg)) + fonts + flutter)
          }
        }
    }
    val filtered = remember(notices, query) { notices.orEmpty().filter { it.titles.any { title -> title.contains(query, true) } || it.text.contains(query, true) } }
    DeferredOperationProgress(notices == null, "licenses", "licenses.loading", "正在读取许可…", "正在整理软件包信息")
    LazyColumn(Modifier.fillMaxSize().testTag("screen.licenses"), contentPadding = PaddingValues(12.dp).withChromeInsets(chromeInsets), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { ChromeSearchField(query, { query = it }, "搜索软件包或许可", "licenses.search") }
        items(filtered, key = { it.id }) { notice ->
            val isExpanded = expanded == notice.id
            val disclosure = updateTransition(isExpanded, label = "licenseDisclosure")
            val angle = if (reduceMotion) rememberUpdatedState(if (isExpanded) -90f else 90f)
                else disclosure.animateFloat(transitionSpec = { spring(stiffness = Spring.StiffnessMediumLow) },
                    label = "licenseChevron") { if (it) -90f else 90f }
            Card(Modifier.fillMaxWidth().testTag("licenses.group.${notice.id}"), cornerRadius = 24.dp) {
                BasicComponent(title = notice.titles.joinToString(" · "), onClick = { expanded = if (isExpanded) null else notice.id }, modifier = Modifier.testTag("licenses.toggle.${notice.id}"),
                    endActions = { Icon(StarMarkIcons.ChevronRight, if (isExpanded) "收起许可" else "展开许可",
                        Modifier.size(16.dp).graphicsLayer { rotationZ = angle.value }, tint = MiuixTheme.colorScheme.onSurfaceVariantSummary) })
                if (reduceMotion) {
                    if (isExpanded) LicenseNoticeBody(notice)
                } else disclosure.AnimatedVisibility(visible = { it },
                    enter = expandVertically(expandFrom = Alignment.Top) + fadeIn(),
                    exit = shrinkVertically(shrinkTowards = Alignment.Top) + fadeOut()) {
                    LicenseNoticeBody(notice)
                }
            }
        }
        if (notices != null && filtered.isEmpty()) item { EmptyState("没有匹配的许可", "请尝试其他软件包名称。") }
    }
}

@Composable
private fun LicenseNoticeBody(notice: LicenseNoticeGroup) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp).testTag("licenses.text.${notice.id}")) {
        for (chunk in remember(notice.text) { notice.text.chunked(6000) }) {
            Text(chunk, style = MiuixTheme.textStyles.footnote1, modifier = Modifier.padding(bottom = 8.dp))
        }
    }
}

private fun java.io.Reader.readNoticeText(limit: Int = 8 * 1024 * 1024): String {
    val result = StringBuilder()
    val buffer = CharArray(8192)
    while (result.length < limit) {
        val count = read(buffer, 0, minOf(buffer.size, limit - result.length))
        if (count < 0) return result.toString()
        result.append(buffer, 0, count)
    }
    if (read() != -1) result.append("\n许可文件超过显示上限。完整许可随应用资源打包。")
    return result.toString()
}
