package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.unit.Density
import top.yukonga.miuix.kmp.blur.*
import top.yukonga.miuix.kmp.material.isRuntimeShaderSupported

/** Vendor background blur must share the Activity window with the Flutter texture. */
internal class ChromeOverlayState {
    class Entry(val owner: Any, val acceptsInput: State<Boolean>, val content: @Composable () -> Unit)
    val entries = mutableStateListOf<Entry>()
    // Menus release input as soon as they start closing. Blocking dialogs keep
    // ownership until their entire scrim is gone, including during reversals.
    val inputOwner: Any? get() = entries.lastOrNull { it.acceptsInput.value }?.owner

    fun show(owner: Any, acceptsInput: State<Boolean>, content: @Composable () -> Unit) {
        entries.add(Entry(owner, acceptsInput, content))
    }
    fun remove(owner: Any) {
        val index = entries.indexOfFirst { it.owner === owner }
        // A menu may launch an independent dialog before its exit animation finishes.
        // Nested registrations dispose with their own composition; do not remove newer owners.
        if (index >= 0) entries.removeAt(index)
    }
}

private val LocalChromeOverlay = staticCompositionLocalOf<ChromeOverlayState?> { null }

@Composable
internal fun ChromeOverlayHost(content: @Composable () -> Unit) {
    val host = remember { ChromeOverlayState() }
    val inputOwner = host.inputOwner
    val keyboard = LocalSoftwareKeyboardController.current
    val effects = LocalStarMarkEffects.current
    // Never replay native blur Views into a captured scene: that shifts their sampling.
    val record = host.entries.isNotEmpty() && effects.glass && !effects.systemGlass && isRuntimeShaderSupported()
    val backdrop = rememberExternalPhotoBackdrop(record)
    CompositionLocalProvider(LocalChromeOverlay provides host) {
        Box(Modifier.fillMaxSize()) {
            Box(Modifier.fillMaxSize().focusGroup()
                .then(if (record) Modifier.layerBackdrop(backdrop) else Modifier).then(if (inputOwner != null)
                Modifier.focusProperties { canFocus = false }.clearAndSetSemantics {}
                else Modifier)) {
                content()
            }
            var sources = listOf<Backdrop>(backdrop)
            host.entries.toList().forEach { entry ->
                val previousSources = sources
                val captured = key(entry.owner) {
                    val captured = rememberLayerBackdrop()
                    val source = remember(previousSources) { StackedBackdrop(previousSources) }
                    val active = entry.owner === inputOwner
                    val focus = remember { FocusRequester() }
                    var ownsFocus by remember { mutableStateOf(false) }
                    Box(Modifier.fillMaxSize().scrollBoundaryHaptics().focusProperties {
                        canFocus = active
                        if (active) onExit = { cancelFocusChange() }
                    // Focus the non-editable modal container, not its first/last input.
                    // Its children still participate in keyboard navigation and the trap.
                    }.onFocusChanged { ownsFocus = it.hasFocus }.focusRequester(focus).focusable()
                        // An exiting popup releases input before it stops sampling its parent.
                        .then(if (record && entry.owner !== host.entries.lastOrNull()?.owner) Modifier.layerBackdrop(captured) else Modifier)
                        .then(if (active) Modifier else Modifier.clearAndSetSemantics {})) {
                        CompositionLocalProvider(LocalChromeBackdrop provides source, LocalChromeOverlayActive provides active) {
                            entry.content()
                        }
                    }
                    LaunchedEffect(active) {
                        // A child may have already acquired focus while another overlay exits.
                        if (active && !ownsFocus && focus.requestFocus()) keyboard?.hide()
                    }
                    captured
                }
                sources = sources + captured
            }
        }
    }
}

internal val LocalChromeOverlayActive = staticCompositionLocalOf { true }

/** Each popup samples the already drawn layers below it, never itself or its children. */
private class StackedBackdrop(private val layers: List<Backdrop>) : Backdrop {
    override val isCoordinatesDependent = true
    override val offsetResidualX get() = layers.first().offsetResidualX
    override val offsetResidualY get() = layers.first().offsetResidualY
    override val backdropCoordinates get() = layers.first().backdropCoordinates
    override fun DrawScope.drawBackdrop(density: Density, coordinates: LayoutCoordinates?, layerBlock: (GraphicsLayerScope.() -> Unit)?, downscaleFactor: Float) {
        layers.forEach { layer -> with(layer) { drawBackdrop(density, coordinates, layerBlock, downscaleFactor) } }
    }
}

@Composable
internal fun ChromeOverlay(acceptsInput: Boolean = true, content: @Composable () -> Unit) {
    val host = checkNotNull(LocalChromeOverlay.current) { "ChromeOverlay requires the Activity overlay host" }
    val owner = remember { Any() }
    val interactive = rememberUpdatedState(acceptsInput)
    val latestContent by rememberUpdatedState(content)
    DisposableEffect(host, owner) {
        host.show(owner, interactive) { latestContent() }
        onDispose { host.remove(owner) }
    }
}
