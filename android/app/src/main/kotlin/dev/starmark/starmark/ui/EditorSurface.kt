package dev.starmark.starmark.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import kotlinx.coroutines.flow.StateFlow

/** The Compose overlay owns viewport geometry and system chrome, independent of Flutter's lifecycle. */
internal class EditorSurface(
    private val activity: ComponentActivity,
    private val host: MiuixHostLayout,
    private val onCommand: (String, Map<String, Any?>) -> Unit,
    private val vendorBlurAvailable: () -> Boolean,
    private val present: (Int, Float) -> Unit,
) {
    private val window get() = activity.window
    private var currentSystemBarBackground: Int? = null
    private var canvasHorizontalBias = 0f
    private var lastMaterialSupport: Boolean? = null

    fun install(snapshots: StateFlow<Map<*, *>>, downloads: StateFlow<Map<String, Any>?>) {
        configureEdgeToEdgeWindow(window)
        val nativeShell = ComposeView(activity).apply {
            setViewTreeLifecycleOwner(activity)
            setViewTreeSavedStateRegistryOwner(activity)
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnViewTreeLifecycleDestroyed)
            setBackgroundColor(android.graphics.Color.TRANSPARENT)
            setStarMarkContent(activity.lifecycle) {
                val uiState by snapshots.collectAsState()
                val download by downloads.collectAsState()
                val photoCapture = remember(host) { { host.capturePhotoForChrome() } }
                val photoRevision = ChromePhotoRevision(
                    uiState["page"] as? String,
                    (uiState["photo"] as? Map<*, *>)?.get("id") as? String,
                    (uiState["revision"] as? Number)?.toLong(),
                    (uiState["materialRevision"] as? Number)?.toLong(),
                    uiState["busy"] == true,
                    host.photoGeometryRevision,
                )
                CompositionLocalProvider(
                    LocalVendorBlurAvailable provides vendorBlurAvailable,
                    LocalChromePhotoCapture provides photoCapture,
                    LocalChromePhotoRevision provides photoRevision,
                ) {
                    Box(Modifier.semantics { testTagsAsResourceId = true }) {
                        StarMarkShell(
                            state = download?.let { uiState + mapOf("appUpdate" to it) } ?: uiState,
                            onCommand = onCommand,
                            onCanvasBounds = { bounds ->
                                host.updateViewport(bounds)
                                updateCanvasPresentation(0f)
                            },
                            onEditorViewport = { photo, surface, bias ->
                                val inBatch = (uiState["batch"] as? Map<*, *>)?.get("active") == true
                                host.updateCanvasClip(null, 0f)
                                host.updateViewport(photo, surface, batchFitBias = bias.takeIf { inBatch })
                                updateCanvasPresentation(bias)
                            },
                            onCanvasClip = host::updateCanvasClip,
                            onCanvasMotion = host::updatePageMotion,
                            onMaterialCapability = ::materialCapabilityChanged,
                            onBackgroundColor = { color ->
                                if (currentSystemBarBackground != color) {
                                    currentSystemBarBackground = color
                                    host.setBackgroundColor(color)
                                    updateSystemBarAppearance(window, color)
                                    updateCanvasPresentation(canvasHorizontalBias)
                                }
                            },
                        )
                    }
                }
            }
        }
        host.installShell(nativeShell)
    }

    fun restoreBars() {
        currentSystemBarBackground?.let { updateSystemBarAppearance(window, it) }
            ?: configureEdgeToEdgeWindow(window)
    }

    fun resume() {
        restoreBars()
        materialCapabilityChanged(MiuiMaterialCapability.glassSupported(activity))
    }

    private fun materialCapabilityChanged(supported: Boolean) {
        val previous = lastMaterialSupport
        lastMaterialSupport = supported
        if (previous != null && previous != supported) onCommand("material.changed", emptyMap())
    }

    private fun updateCanvasPresentation(bias: Float) {
        canvasHorizontalBias = bias
        val color = currentSystemBarBackground ?: return
        present(color, bias)
    }
}
