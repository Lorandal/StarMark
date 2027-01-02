package dev.starmark.starmark.ui

import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.graphics.vector.VectorPath
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.symbol.*
import top.yukonga.miuix.kmp.symbol.SymbolWeights
import top.yukonga.miuix.kmp.symbol.VariableSymbol
import top.yukonga.miuix.kmp.symbol.toImageVector

/** Share the same immutable glyphs between the editor, navigation, menus and component samples. */
internal object StarMarkIcons {
    val Add by lazy { MiuixIcons.Symbol.Add.glyph() }
    val Close by lazy { MiuixIcons.Symbol.Close.glyph(18f) }
    val Delete by lazy { MiuixIcons.Symbol.Delete.glyph() }
    val Edit by lazy { MiuixIcons.Symbol.Edit.glyph(18.6f, weight = 380f) }
    val Favorites by lazy { MiuixIcons.Symbol.Favorites.glyph() }
    // The original primary destinations are both solid, even when unselected.
    val Home by lazy { MiuixIcons.Symbol.HomeFill.glyph() }
    val Image by lazy { MiuixIcons.Symbol.Image.glyph(19.5f, weight = 350f) }
    val Location by lazy { MiuixIcons.Symbol.Location.glyph() }
    val More by lazy { MiuixIcons.Symbol.More.glyph() }
    val Ok by lazy { MiuixIcons.Symbol.Ok.glyph() }
    val Redo by lazy { MiuixIcons.Symbol.Redo.glyph(mirror = true) }
    val Refresh by lazy { MiuixIcons.Symbol.Refresh.glyph() }
    val Rename by lazy { MiuixIcons.Symbol.Rename.glyph(19.3f) }
    val SelectAll by lazy { MiuixIcons.Symbol.SelectAll.glyph(19.1f, weight = 360f) }
    val Settings by lazy { MiuixIcons.Symbol.Settings.glyph() }
    val Share by lazy { MiuixIcons.Symbol.Share.glyph() }
    val Timer by lazy { MiuixIcons.Symbol.Timer.glyph() }
    val Undo by lazy { MiuixIcons.Symbol.Undo.glyph(mirror = true) }
    val Forward by lazy { MiuixIcons.Symbol.ChevronForward.glyph(mirror = true) }
    // Previous/next and expand/collapse already rotate their own physical arrow.
    val ChevronRight by lazy { MiuixIcons.Symbol.ChevronForward.glyph() }
}

// Symbols carry font side bearings. Normalize the visible ink just once, keeping the 24dp
// design grid and per-icon proportions from the former vectors without stretching the paths.
private fun VariableSymbol.glyph(
    inkSize: Float = 20f,
    mirror: Boolean = false,
    weight: Float = SymbolWeights.Regular,
): ImageVector {
    val vector = toImageVector(weight = weight)
    val path = vector.root.singleOrNull() as? VectorPath ?: return vector
    val ink = PathParser().addPathNodes(path.pathData).toPath().getBounds()
    if (ink.isEmpty) return vector
    val size = maxOf(ink.width, ink.height) * 24f / inkSize
    return ImageVector.Builder(
        name = vector.name,
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = size,
        viewportHeight = size,
        autoMirror = mirror,
    ).apply {
        addGroup(translationX = size / 2 - ink.center.x, translationY = size / 2 - ink.center.y)
        addPath(pathData = path.pathData, pathFillType = path.pathFillType, fill = path.fill)
        clearGroup()
    }.build()
}
