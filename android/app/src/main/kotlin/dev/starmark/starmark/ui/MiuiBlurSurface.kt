package dev.starmark.starmark.ui

import android.content.Context
import android.graphics.Outline
import android.graphics.Canvas
import android.graphics.Path
import android.os.Build
import android.view.View
import android.view.ViewOutlineProvider
import android.view.MotionEvent
import android.widget.FrameLayout
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionContext
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCompositionContext
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.asComposePath
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.viewinterop.AndroidView
import top.yukonga.miuix.kmp.theme.MiuixTheme
import top.yukonga.miuix.kmp.theme.LocalContentColor
import kotlin.math.roundToInt

/** Only this component's rendered child composition receives the MIUI self-blur property. */
private class MiuiSelfBlurContentView(
    context: Context,
    parentContext: CompositionContext,
    wrapContentHeight: Boolean,
    content: @Composable () -> Unit,
) : FrameLayout(context) {
    private val blur = MiuiSelfBlurController(MiuiViewMethods.lookup(View::class.java))
    private var requestedRadius = 0f
    private var userEnabled = false
    private var systemEnabled = false
    private var acceptInput = true
    private val composition = ComposeView(context).apply {
        setParentCompositionContext(parentContext)
        setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnDetachedFromWindowOrReleasedFromPool)
        setContent {
            // A nested ComposeView owns its own accessibility tree; publish the same stable tags.
            Box((if (wrapContentHeight) Modifier.fillMaxWidth() else Modifier.fillMaxSize()).semantics { testTagsAsResourceId = true }) { content() }
        }
    }

    init {
        clipChildren = false
        clipToPadding = false
        addView(composition, LayoutParams(LayoutParams.MATCH_PARENT, if (wrapContentHeight) LayoutParams.WRAP_CONTENT else LayoutParams.MATCH_PARENT))
    }

    fun configure(radius: Float, enabled: Boolean, accessible: Boolean) {
        requestedRadius = radius
        userEnabled = enabled
        acceptInput = accessible
        importantForAccessibility = if (accessible) IMPORTANT_FOR_ACCESSIBILITY_AUTO else IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        applyBlur()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        refreshCapability()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean = acceptInput && super.dispatchTouchEvent(event)

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (hasWindowFocus) refreshCapability()
    }

    override fun onDetachedFromWindow() {
        blur.apply(this, 0f, false)
        super.onDetachedFromWindow()
    }

    fun release() {
        blur.apply(this, 0f, false)
        composition.disposeComposition()
    }

    private fun refreshCapability() {
        systemEnabled = Build.VERSION.SDK_INT >= 33 && MiuiMaterialCapability.enabled()
        applyBlur()
    }

    private fun applyBlur() {
        blur.apply(this, requestedRadius, userEnabled && systemEnabled && isAttachedToWindow && isHardwareAccelerated)
    }
}

/**
 * On capable MIUI, retain a child ComposeView connected to this parent composition/theme and
 * self-blur its FrameLayout. Ordinary Android keeps the direct Compose path and its valid fades.
 * [radius] is the reference's raw View radius in pixels (Arc dismissal uses 30dp).
 */
@Composable
internal fun MiuiSelfBlurHost(
    radius: Float,
    modifier: Modifier = Modifier,
    accessible: Boolean = true,
    wrapContentHeight: Boolean = false,
    selfBlurEnabled: Boolean = true,
    content: @Composable () -> Unit,
) {
    val effects = LocalStarMarkEffects.current
    val nativeHost = remember(effects.glass, effects.reduceMotion, selfBlurEnabled) {
        selfBlurEnabled && effects.glass && !effects.reduceMotion && Build.VERSION.SDK_INT >= 33 &&
            MiuiMaterialCapability.supportedDevice() && MiuiViewMethods.lookup(View::class.java).selfSupported
    }
    if (!nativeHost) {
        Box(modifier.then(if (accessible) Modifier else Modifier.clearAndSetSemantics {}), propagateMinConstraints = true) { content() }
        return
    }
    MiuiSelfBlurViewHost(radius, modifier, accessible, wrapContentHeight, content)
}

@Composable
internal fun MiuiSelfBlurViewHost(
    radius: Float,
    modifier: Modifier,
    accessible: Boolean,
    wrapContentHeight: Boolean,
    content: @Composable () -> Unit,
) {
    val parentContext = rememberCompositionContext()
    // ComposeView installs the Android display density even when its parent scales the editor.
    val parentDensity by rememberUpdatedState(LocalDensity.current)
    val currentContent by rememberUpdatedState(content)
    AndroidView(
        factory = { context ->
            MiuiSelfBlurContentView(context, parentContext, wrapContentHeight) {
                CompositionLocalProvider(LocalDensity provides parentDensity) { currentContent() }
            }
        },
        modifier = modifier,
        onReset = null,
        onRelease = { it.release() },
        update = { it.configure(radius, enabled = true, accessible = accessible) },
    )
}

/** This View is only a backdrop under one component, never the Activity or photo TextureView. */
private class MiuiBackdropView(context: Context, private val onWindowFallback: () -> Unit) : FrameLayout(context) {
    private val materialView = View(context)
    private val excludedCorners = Path()
    private val materialBoundary = Path()
    private var dark = false
    private var userEnabled = false
    private var blurRadius = 0
    private var cornerRadius = 0f
    private var cornerKind = CornerKind.Fixed
    private var passWindow = false
    private var role = ChromeMaterialRole.Standard
    private var strength = 1f
    private var showRim = true
    private var invocationFailed = false
    private var appliedNative = false
    private var appliedRadius = -1
    private var appliedPassWindow = false
    private var appliedDark: Boolean? = null
    private var appliedRole = ChromeMaterialRole.Standard
    private var appliedStrength = -1f
    private var appliedRim = true

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        isClickable = false
        clipChildren = false
        clipToPadding = false
        setBackgroundColor(android.graphics.Color.TRANSPARENT)
        addView(materialView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        materialView.setBackgroundColor(android.graphics.Color.TRANSPARENT)
        // Keep the original native radius: the vendor optical shader reads this
        // RoundRect. A rectangular proxy changes the glass/refraction itself.
        runCatching { MiuiViewMethods.lookup(View::class.java).smoothCorner?.invoke(materialView, false) }
        materialView.clipToOutline = true
        materialView.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                val frame = cornerKind.resolve(view.width.toFloat(), view.height.toFloat(), cornerRadius)
                val left = frame.left.roundToInt()
                val top = frame.top.roundToInt()
                outline.setRoundRect(left, top, left + frame.width.roundToInt(), top + frame.height.roundToInt(), frame.opticalRadius)
            }
        }
    }

    fun configure(dark: Boolean, enabled: Boolean, radius: Float, corners: Float, passWindow: Boolean, shadow: Float,
        role: ChromeMaterialRole, strength: Float, cornerKind: CornerKind, showRim: Boolean = true) {
        val nextRadius = miuiBlurRadius(radius)
        if (appliedNative && appliedRole != role) clearNative()
        val outlineChanged = cornerRadius != corners || this.cornerKind != cornerKind
        val materialChanged = this.dark != dark || userEnabled != enabled || blurRadius != nextRadius || this.passWindow != passWindow || this.role != role || this.strength != strength || this.showRim != showRim
        this.dark = dark
        userEnabled = enabled
        blurRadius = nextRadius
        this.passWindow = passWindow
        this.role = role
        this.strength = strength
        this.showRim = showRim
        // setMiShadow owns elevation (64 px for Regular). Resetting it on every
        // recomposition erased the cached shadow without reapplying the material.
        val api = SystemChromeApi.lookup(View::class.java)
        val hasShadow = if (role == ChromeMaterialRole.Navigation) api.supportsNavigationShadow else api.supportsShadow
        if (!hasShadow) materialView.elevation = shadow
        if (outlineChanged) {
            cornerRadius = corners
            this.cornerKind = cornerKind
            materialView.invalidateOutline()
            updateCornerClip()
        }
        if (materialChanged) applyMaterial()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        materialView.invalidateOutline()
        updateCornerClip()
    }

    private fun updateCornerClip() {
        excludedCorners.rewind()
        materialBoundary.rewind()
        invalidate()
        if (width <= 0 || height <= 0) return
        val frame = cornerKind.resolve(width.toFloat(), height.toFloat(), cornerRadius)
        if (frame.kind == CornerKind.Circle || frame.radius <= 0f) return
        materialBoundary.asComposePath().addCornerFrame(frame)
        excludedCorners.fillType = Path.FillType.WINDING
        excludedCorners.addRoundRect(0f, 0f, frame.width, frame.height, frame.opticalRadius, frame.opticalRadius, Path.Direction.CW)
        // Remove only the narrow filled sliver between the original circle and
        // its G2 shoulder. Bounding-rectangle minus G2 would erase native shadow
        // in the empty corners and recreate the pale rectangular seam.
        if (!excludedCorners.op(materialBoundary, Path.Op.DIFFERENCE)) {
            excludedCorners.rewind()
            android.util.Log.w("StarMarkMaterial", "Local G2 material mask could not be composed")
        }
    }

    override fun dispatchDraw(canvas: Canvas) {
        val checkpoint = canvas.save()
        if (!excludedCorners.isEmpty) canvas.clipOutPath(excludedCorners)
        super.dispatchDraw(canvas)
        canvas.restoreToCount(checkpoint)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        applyMaterial()
    }

    override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
        super.onWindowFocusChanged(hasWindowFocus)
        if (hasWindowFocus) appliedDark = null
        if (hasWindowFocus) applyMaterial()
    }

    override fun onDetachedFromWindow() {
        clearNative()
        super.onDetachedFromWindow()
    }

    private fun clearNative() {
        if (appliedNative) {
            SystemChromeApi.lookup(View::class.java).clear(this, materialView, appliedRole)
            val methods = MiuiViewMethods.lookup(View::class.java)
            runCatching { methods.backgroundRadius?.invoke(this, 0) }
            runCatching { methods.backgroundMode?.invoke(this, 0) }
            methods.setPassWindow(this, false)
        }
        appliedNative = false
        appliedRadius = -1
        appliedPassWindow = false
        appliedDark = null
    }

    private fun applyMaterial() {
        val permitted = userEnabled && isAttachedToWindow && isHardwareAccelerated && !invocationFailed && MiuiMaterialCapability.glassSupported(context)
        val methods = if (permitted) MiuiViewMethods.lookup(View::class.java) else null
        val passAllowed = !passWindow || methods?.canPassWindow(this, context.packageName) == true
        if (permitted && passAllowed && methods != null) {
            if ((!appliedNative || appliedPassWindow != passWindow) &&
                (passWindow || appliedPassWindow) && !methods.setPassWindow(this, passWindow)) {
                // Cross-window denial affects this popup only, not the device's ordinary glass.
                onWindowFallback()
                clearNative()
                materialView.setBackgroundColor(uiBlurFallbackArgb(dark).toInt())
                return
            }
            val success = runCatching {
                if (!appliedNative || appliedRadius != blurRadius || appliedPassWindow != passWindow || appliedDark != dark || appliedRole != role || appliedStrength != strength || appliedRim != showRim) {
                    check(SystemChromeApi.lookup(View::class.java).apply(this, materialView,
                        blurRadius, resources.displayMetrics.density, dark, role, strength,
                        tryGlassOptics = MiuiMaterialCapability.glassOpticsEligible, showRim = showRim))
                }
            }.isSuccess
            if (success) {
                appliedNative = true
                appliedRadius = blurRadius
                appliedPassWindow = passWindow
                appliedDark = dark
                appliedRole = role
                appliedStrength = strength
                appliedRim = showRim
                // The reference's color blend sequence is the material; a second translucent
                // drawable would flatten its contrast and tint both themes a second time.
                materialView.setBackgroundColor(android.graphics.Color.TRANSPARENT)
                return
            }
            // A vendor may expose a method but deny its invocation. Do not retry every frame.
            invocationFailed = true
            if (role == ChromeMaterialRole.Navigation) onWindowFallback() else MiuiMaterialCapability.markGlassFailure()
            // Clear partial setup even when a later call failed.
            appliedNative = true
        }
        // A popup may lack cross-window permission even when ordinary glass works.
        // Fall back for that popup alone instead of disabling glass application-wide.
        if (permitted && !passAllowed) onWindowFallback()
        clearNative()
        val fallback = if (role == ChromeMaterialRole.Navigation) ChromeMaterialRecipe.navigationSolid(dark) else uiBlurFallbackArgb(dark)
        materialView.setBackgroundColor(fallback.toInt())
    }
}

/** Native rendering only. The owner selects a replacement when a window denies blur. */
@Composable
internal fun NativeMiuiBlurSurface(
    modifier: Modifier,
    cornerRadius: Dp,
    blurRadius: Dp,
    shadowElevation: Dp,
    passWindow: Boolean,
    role: ChromeMaterialRole,
    strength: Float,
    cornerKind: CornerKind,
    showRim: Boolean,
    onWindowFallback: () -> Unit,
    content: @Composable () -> Unit,
) {
    val dark = MiuixTheme.colorScheme.background.luminance() < .5f
    val effects = LocalStarMarkEffects.current
    val fallback by rememberUpdatedState(onWindowFallback)
    val density = LocalDensity.current
    val radiusPx = with(density) { blurRadius.toPx() }
    val cornersPx = with(density) { cornerRadius.toPx() }
    val shadowPx = with(density) { shadowElevation.toPx() }
    // Keep the native outline/elevation on the material View. The material and the sharp
    // content share one measured box, with no additional Compose Surface clip around them.
    CompositionLocalProvider(LocalContentColor provides MiuixTheme.colorScheme.onSurface) {
        Box(modifier.semantics { isTraversalGroup = true }, propagateMinConstraints = true) {
            AndroidView(
                factory = { MiuiBackdropView(it) { fallback() } },
                modifier = Modifier.matchParentSize(),
                update = { it.configure(dark, effects.systemGlass, radiusPx, cornersPx, passWindow, shadowPx, role, strength, cornerKind, showRim) },
            )
            content()
        }
    }
}
