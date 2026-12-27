package dev.starmark.starmark.ui

import android.content.Context
import android.os.Build
import android.provider.Settings
import android.view.View
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.lang.reflect.Method

/** Runtime support is shared by theme selection and the native blur surfaces. */
internal object MiuiMaterialCapability {
    private var glassFailed by mutableStateOf(false)
    private val vendorDevice: Boolean by lazy {
        listOf(Build.MANUFACTURER, Build.BRAND).any { value ->
            value.equals("xiaomi", true) || value.equals("redmi", true) || value.equals("poco", true)
        }
    }
    private val propertyMethod: Method? by lazy {
        if (!vendorDevice || Build.VERSION.SDK_INT < 33) null else runCatching {
            Class.forName("android.os.SystemProperties").getMethod("get", String::class.java, String::class.java)
        }.getOrNull()
    }
    private val booleanPropertyMethod: Method? by lazy {
        if (!vendorDevice || Build.VERSION.SDK_INT < 33) null else runCatching {
            Class.forName("android.os.SystemProperties").getMethod("getBoolean", String::class.java, Boolean::class.javaPrimitiveType!!)
        }.getOrNull()
    }

    val glassOpticsEligible: Boolean by lazy {
        fun read(key: String) = runCatching { propertyMethod?.invoke(null, key, "") as? String }.getOrNull()
        usesHyperOsNavigationOptics(
            brand = Build.BRAND,
            osVersions = listOf(read("ro.mi.os.version.name"), read("ro.mi.os.version.code"), read("ro.mi.os.version.incremental")),
            androidIncremental = Build.VERSION.INCREMENTAL,
            legacyMiuiVersion = read("ro.miui.ui.version.name"),
        )
    }

    // Re-read on attach/focus/update: users and power-saving modes can switch support at runtime.
    fun supportedDevice(): Boolean = vendorDevice && Build.VERSION.SDK_INT >= 33

    fun enabled(): Boolean = runCatching {
        propertyMethod?.invoke(null, "persist.sys.background_blur_supported", "false") == "true"
    }.getOrDefault(false)

    fun glassSupported(context: Context): Boolean {
        if (!supportedDevice() || glassFailed) return false
        val profile = GlassProfileRegistry.current
        if (profile.shader.size != 42 || profile.shader.any { !it.isFinite() }) return false
        val bionic = runCatching {
            booleanPropertyMethod?.invoke(null, "persist.sys.bionic_material_supported", false) == true
        }.getOrDefault(false)
        val settingEnabled = runCatching { Settings.Secure.getInt(context.contentResolver, "background_blur_enable", 0) == 1 }.getOrDefault(false)
        val style = runCatching { Settings.Secure.getInt(context.contentResolver, "material_style", -1) }.getOrDefault(-1)
        val api = SystemGlassApi.lookup(View::class.java)
        return isSystemGlassReady(Build.VERSION.SDK_INT, enabled(), bionic, settingEnabled, style, api.supported && api.supportsRadii)
    }

    fun markGlassFailure() { glassFailed = true }
}
