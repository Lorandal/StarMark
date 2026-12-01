package dev.starmark.starmark.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.basic.IconButton
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.preference.ArrowPreference
import top.yukonga.miuix.kmp.preference.RadioButtonPreference
import top.yukonga.miuix.kmp.squircle.squircleSurface
import top.yukonga.miuix.kmp.theme.MiuixTheme

internal fun Map<*, *>.usesPresetModelPicker(panel: String?): Boolean =
    panel == "models" && !obj("staruw").flag("enabled")

internal fun searchPresetModels(models: List<Map<*, *>>, query: String): List<Map<*, *>> {
    fun normalize(value: String) = value.lowercase(java.util.Locale.ROOT)
        .replace("红米", "redmi").replace("紅米", "redmi").replace("小米", "xiaomi")
        .filter { it.isLetterOrDigit() }
    val term = normalize(query)
    if (term.isEmpty()) return emptyList()
    return models.mapNotNull { model ->
        val names = listOf(normalize(model.text("title"))) +
            (model["aliases"] as? List<*>).orEmpty().filterIsInstance<String>().map(::normalize)
        val rank = when {
            term in names -> 0
            names.any { it.contains(term) } -> 1
            normalize(model.text("series")).contains(term) -> 2
            else -> return@mapNotNull null
        }
        rank to model
    }.sortedBy { it.first }.map { it.second }
}

@Composable
internal fun PresetModelPicker(
    state: Map<*, *>, command: UiCommand, close: () -> Unit,
    modifier: Modifier = Modifier, contentPadding: PaddingValues = PaddingValues(0.dp),
    inline: Boolean = false, active: Boolean = true,
) {
    val models = remember(state["models"]) { state.rows("models") }
    val groups = remember(models) { models.groupBy { it.text("series").ifBlank { "其他型号" } } }
    val current = state.obj("document").text("modelId")
    val selected = remember(models, current) { models.firstOrNull { it.text("id") == current } }
    val enabled = state.editable()
    var series by rememberSaveable { mutableStateOf<String?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    val term = query.trim()
    val currentSeries = series?.takeIf { term.isEmpty() && it in groups }
    val showGroups = currentSeries == null && term.isEmpty()
    val visibleModels = remember(models, currentSeries, term) {
        if (term.isEmpty()) currentSeries?.let(groups::get).orEmpty()
        else searchPresetModels(models, term)
    }
    val list = rememberLazyListState()
    var rootIndex by rememberSaveable { mutableIntStateOf(0) }
    var rootOffset by rememberSaveable { mutableIntStateOf(0) }
    var beforeSearchIndex by rememberSaveable { mutableIntStateOf(0) }
    var beforeSearchOffset by rememberSaveable { mutableIntStateOf(0) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    fun openSeries(next: String?) {
        focus.clearFocus()
        keyboard?.hide()
        if (next != null) {
            rootIndex = list.firstVisibleItemIndex
            rootOffset = list.firstVisibleItemScrollOffset
        }
        series = next
        list.requestScrollToItem(if (next == null) rootIndex else 0, if (next == null) rootOffset else 0)
    }
    fun choose(id: String) {
        focus.clearFocus()
        keyboard?.hide()
        command.send("model.choose", "id" to id)
        close()
    }
    fun search(next: String) {
        if (term.isEmpty() && next.isNotBlank()) {
            beforeSearchIndex = list.firstVisibleItemIndex
            beforeSearchOffset = list.firstVisibleItemScrollOffset
        }
        query = next
        if (next.isBlank()) list.requestScrollToItem(beforeSearchIndex, beforeSearchOffset)
        else list.requestScrollToItem(0)
    }
    BackHandler(active && currentSeries != null && WindowInsets.ime.getBottom(LocalDensity.current) == 0) { openSeries(null) }
    val radius = if (state.obj("template").flag("active")) 20.dp else 24.dp
    // The heading and search field scroll with the choices, even when the IME leaves only one row.
    Box(modifier, propagateMinConstraints = true) {
        LazyColumn(Modifier.fillMaxWidth().testTag("model.list"), state = list, contentPadding = contentPadding) {
            if (inline || currentSeries != null) item(key = "heading") {
                Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    IconButton({
                        if (currentSeries != null) openSeries(null) else close()
                    }, Modifier.size(48.dp).testTag("editor.inline.back")) { Icon(ReferenceIcons.Back, "返回") }
                    Text(currentSeries ?: "预设型号", style = MiuixTheme.textStyles.headline1)
                }
            }
            item(key = "search") {
                ChromeSearchField(query, ::search, "搜索型号", "model.search",
                    modifier = Modifier.padding(bottom = 12.dp), enabled = enabled)
            }
            if (term.isEmpty()) item(key = "auto") {
                RadioButtonPreference("按照片自动匹配", current.isEmpty(), { choose("") }, enabled = enabled,
                    modifier = Modifier.modelRowSurface(radius, first = true, last = if (showGroups) groups.isEmpty() else visibleModels.isEmpty())
                        .testTag("model.auto"))
            }
            if (showGroups) {
                itemsIndexed(groups.keys.toList(), key = { _, name -> "series.$name" }) { index, name ->
                    ArrowPreference(name, summary = selected?.takeIf { it in groups.getValue(name) }?.text("title"),
                        enabled = enabled, onClick = hapticClick { openSeries(name) },
                        modifier = Modifier.modelRowSurface(radius, last = index == groups.size - 1).testTag("model.series.$name"))
                }
            } else {
                itemsIndexed(visibleModels, key = { _, model -> "model.${model.text("id")}" }) { index, model ->
                    val id = model.text("id")
                    RadioButtonPreference(model.text("title"), current == id, { choose(id) }, enabled = enabled,
                        modifier = Modifier.modelRowSurface(radius, first = term.isNotEmpty() && index == 0,
                            last = index == visibleModels.lastIndex).testTag("model.$id"))
                }
                if (term.isNotEmpty() && visibleModels.isEmpty()) item(key = "empty") {
                    SupportingText("没有匹配的型号", Modifier.padding(EditorSettingsDefaults.RowPadding))
                }
            }
        }
    }
}

@Composable
private fun Modifier.modelRowSurface(radius: Dp, first: Boolean = false, last: Boolean): Modifier {
    val top = if (first) radius else 0.dp
    val bottom = if (last) radius else 0.dp
    return squircleSurface(glassNestedFill(MiuixTheme.colorScheme.surfaceContainer), top, top, bottom, bottom)
}
