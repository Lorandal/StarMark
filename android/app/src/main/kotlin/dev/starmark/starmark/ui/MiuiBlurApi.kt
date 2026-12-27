package dev.starmark.starmark.ui

import java.lang.reflect.Method
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.roundToInt

internal enum class UiBlurBackend { Solid, MiuiView }
internal fun uiBlurBackend(sdk: Int, systemEnabled: Boolean, userEnabled: Boolean, methodsPresent: Boolean) =
    if (sdk >= 33 && systemEnabled && userEnabled && methodsPresent) UiBlurBackend.MiuiView else UiBlurBackend.Solid

internal fun uiBlurFallbackArgb(dark: Boolean): Long = ChromeMaterialRecipe.solid(dark)
internal fun miuiBlurRadius(radius: Float): Int = if (radius.isFinite()) radius.roundToInt().coerceIn(0, 400) else 0

/** Missing methods, including both self-blur overloads, are cached as null. */
internal class MiuiViewMethods private constructor(private val type: Class<*>) {
    private fun method(name: String, vararg args: Class<*>): Method? = runCatching { type.getMethod(name, *args) }.getOrNull()
    val backgroundMode = method("setMiBackgroundBlurMode", Int::class.javaPrimitiveType!!)
    val backgroundRadius = method("setMiBackgroundBlurRadius", Int::class.javaPrimitiveType!!)
    val backgroundScale = method("setMiBackgroundBlurScaleRatio", Float::class.javaPrimitiveType!!)
    val selfBlur3 = method("setMiSelfBlur", Int::class.javaPrimitiveType!!, ArrayList::class.java, Int::class.javaPrimitiveType!!)
    val selfBlur2 = method("setMiSelfBlur", Int::class.javaPrimitiveType!!, ArrayList::class.java)
    val selfType = method("setMiSelfBlurType", Int::class.javaPrimitiveType!!)
    val smoothCorner = method("setSmoothCornerEnabled", Boolean::class.javaPrimitiveType!!)
    val passWindow = method("setPassWindowBlurEnabled", Boolean::class.javaPrimitiveType!!)
    val passWindowWhitelisted = method("isPassWindowBlurWhitelisted", String::class.java)
    val backgroundSupported get() = backgroundMode != null && backgroundRadius != null && backgroundScale != null
    val selfSupported get() = selfBlur3 != null || selfBlur2 != null

    fun canPassWindow(target: Any, packageName: String): Boolean = runCatching {
        passWindow != null && passWindowWhitelisted?.invoke(target, packageName) == true
    }.getOrDefault(false)

    fun setPassWindow(target: Any, enabled: Boolean): Boolean = runCatching {
        val setter = passWindow ?: return false
        val result = setter.invoke(target, enabled)
        result !is Boolean || result
    }.getOrDefault(false)

    companion object {
        private val cache = ConcurrentHashMap<Class<*>, MiuiViewMethods>()
        fun lookup(type: Class<*>): MiuiViewMethods = cache.getOrPut(type) { MiuiViewMethods(type) }
    }
}

/**
 * TransformAnimation supplies (radius, null); ArcAnimation first tries (radius, null, 0).
 * The ArrayList is optional blend configuration, not a synthetic blur kernel. A failed extended
 * signature falls back once to the older signature and stays on that working path thereafter.
 */
internal class MiuiSelfBlurController(private val methods: MiuiViewMethods) {
    private var extendedUsable = methods.selfBlur3 != null
    private var legacyUsable = methods.selfBlur2 != null
    private var typeConfigured = false
    private var applied = false
    private var lastRadius: Int? = null

    fun apply(target: Any, radius: Float, permitted: Boolean): Boolean {
        if (!permitted) {
            if (applied) invokeRadius(target, 0)
            applied = false
            lastRadius = null
            return false
        }
        if (!extendedUsable && !legacyUsable) return false
        val nextRadius = miuiBlurRadius(radius)
        if (applied && lastRadius == nextRadius) return true
        if (!typeConfigured) {
            // Gaussian is the reference default. Old platforms need no explicit type setter.
            runCatching { methods.selfType?.invoke(target, 0) }
            typeConfigured = true
        }
        val success = invokeRadius(target, nextRadius)
        applied = success
        lastRadius = if (success) nextRadius else null
        return success
    }

    private fun invokeRadius(target: Any, radius: Int): Boolean {
        if (extendedUsable) {
            if (runCatching { methods.selfBlur3!!.invoke(target, radius, null, 0) }.isSuccess) return true
            extendedUsable = false
        }
        if (legacyUsable) {
            if (runCatching { methods.selfBlur2!!.invoke(target, radius, null) }.isSuccess) return true
            legacyUsable = false
        }
        return false
    }
}
