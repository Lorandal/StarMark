package dev.starmark.starmark.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.basic.Text
import top.yukonga.miuix.kmp.theme.MiuixTheme

@Composable
internal fun ColorHexField(
    value: TextFieldValue,
    color: Color,
    enabled: Boolean,
    valid: Boolean,
    change: (TextFieldValue) -> Unit,
) {
    val colors = MiuixTheme.colorScheme
    val focus = LocalFocusManager.current
    var focused by remember { mutableStateOf(false) }
    val shape = MiuixCornerShape(10.dp)
    val warning = "请输入 6 位 RGB 或 8 位 ARGB 色值"
    val outline = when {
        !valid -> colors.error
        focused -> colors.primary
        else -> Color.Transparent
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        BasicTextField(
            value = value,
            onValueChange = change,
            singleLine = true,
            enabled = enabled,
            modifier = Modifier.fillMaxWidth().testTag("color.hex")
                .semantics {
                    contentDescription = "十六进制色值"
                    if (!valid) error(warning)
                }
                .onFocusChanged {
                    if (it.isFocused && !focused) change(value.copy(selection = TextRange(0, value.text.length)))
                    focused = it.isFocused
                },
            textStyle = MiuixTheme.textStyles.body1.copy(
                color = colors.onSurface, textAlign = TextAlign.End, textDirection = TextDirection.Ltr,
            ),
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(
                keyboardType = KeyboardType.Ascii, capitalization = KeyboardCapitalization.Characters,
                autoCorrectEnabled = false, imeAction = ImeAction.Done,
            ),
            keyboardActions = KeyboardActions(onDone = { if (valid) focus.clearFocus() }),
            decorationBox = { input ->
                Row(Modifier.fillMaxWidth().heightIn(min = EditorSettingsDefaults.TouchTarget)
                    .background(glassNestedFill(colors.surfaceContainerHigh), shape)
                    .border(1.dp, outline, shape)
                    .padding(horizontal = EditorSettingsDefaults.RowInset, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.size(28.dp).clip(CircleShape).drawBehind {
                        if (color.alpha < 1f) {
                            val cell = size.minDimension / 4
                            drawRect(Color.White)
                            for (row in 0..3) for (col in (row % 2)..3 step 2) {
                                drawRect(Color.LightGray, Offset(col * cell, row * cell), Size(cell, cell))
                            }
                        }
                        drawRect(color)
                    }.border(1.dp, colors.onSurface.copy(alpha = .16f), CircleShape))
                    Text("HEX", style = MiuixTheme.textStyles.body2, color = colors.onSurfaceVariantSummary)
                    Box(Modifier.weight(1f), propagateMinConstraints = true) { input() }
                }
            },
        )
        if (!valid) Text(warning, style = MiuixTheme.textStyles.footnote1, color = colors.error,
            modifier = Modifier.testTag("color.hex.error"))
    }
}
