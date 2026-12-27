package dev.starmark.starmark.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

/** Persist pending input only while its source document field is unchanged.
 * rememberSaveable inputs alone cannot validate state restored after a route leaves. */
@Composable
internal fun <T : Any> rememberDocumentField(source: T, initial: T = source): MutableState<T> = key("bound-document-field-v1") {
    @Suppress("UNCHECKED_CAST")
    val saver = listSaver<MutableState<T>, Any>(
        save = { listOf(source, it.value) },
        restore = { saved -> mutableStateOf(if (saved.size == 2 && saved[0] == source) saved[1] as T else source) },
    )
    rememberSaveable(source, saver = saver) { mutableStateOf(initial) }
}

/** Keep the name in view when a field is empty or has keyboard focus. */
@Composable
internal fun PanelTextField(
    value: String, onValueChange: (String) -> Unit, title: String, tag: String, enabled: Boolean,
    modifier: Modifier = Modifier, placeholder: String = "", compact: Boolean = false, halfWidth: Boolean = true,
) {
    var focused by remember { mutableStateOf(false) }
    val colors = MiuixTheme.colorScheme
    val textColor = if (enabled) colors.onSurface else colors.disabledOnSecondaryVariant
    val shape = MiuixCornerShape(10.dp)
    val fieldSurface = Modifier.background(glassNestedFill(colors.surfaceContainerHigh), shape)
        .border(1.dp, if (focused) colors.primary else Color.Transparent, shape)
    val alignment = if (compact) TextAlign.Start else TextAlign.End
    val style = if (compact) MiuixTheme.textStyles.body1 else MiuixTheme.textStyles.body2
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        enabled = enabled,
        singleLine = true,
        textStyle = style.copy(color = textColor, textAlign = alignment),
        cursorBrush = SolidColor(colors.primary),
        modifier = modifier.fillMaxWidth()
            .testTag(tag).semantics { contentDescription = title }.onFocusChanged { focused = it.isFocused },
        decorationBox = { input ->
            val entry: @Composable () -> Unit = {
                if (value.isEmpty() && placeholder.isNotEmpty()) Text(
                    placeholder, style = style, color = colors.onSurfaceVariantSummary,
                    textAlign = alignment, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                input()
            }
            if (compact) {
                Column(
                    Modifier.fillMaxWidth().heightIn(min = EditorSettingsDefaults.RowMinHeight)
                        .then(fieldSurface).padding(8.dp), verticalArrangement = Arrangement.Center,
                ) {
                    Text(title, style = MiuixTheme.textStyles.footnote1, color = colors.onSurfaceVariantSummary)
                    Box(Modifier.fillMaxWidth().testTag("$tag.input")) { entry() }
                }
            } else {
                Row(
                    Modifier.fillMaxWidth().heightIn(min = EditorSettingsDefaults.RowMinHeight)
                        .padding(horizontal = EditorSettingsDefaults.RowInset, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(title, style = MiuixTheme.textStyles.headline1, fontWeight = FontWeight.Medium, color = textColor)
                    HalfWidthTextInput(Modifier.weight(1f), enabled = halfWidth) {
                        Box(
                            Modifier.fillMaxWidth().heightIn(min = 36.dp).testTag("$tag.input")
                                .then(fieldSurface).padding(horizontal = 10.dp, vertical = 4.dp),
                            contentAlignment = Alignment.CenterEnd,
                        ) { entry() }
                    }
                }
            }
        },
    )
}
