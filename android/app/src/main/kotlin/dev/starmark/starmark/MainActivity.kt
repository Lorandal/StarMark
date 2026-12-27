package dev.starmark.starmark

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.FrameLayout
import dev.starmark.starmark.bridge.EditorChannel
import dev.starmark.starmark.bridge.LaunchUpdateGate
import dev.starmark.starmark.bridge.NativeServicesChannel
import dev.starmark.starmark.bridge.TransferHost
import dev.starmark.starmark.bridge.canInstall
import dev.starmark.starmark.ui.AlbumPickerActivity
import dev.starmark.starmark.ui.EditorSurface
import dev.starmark.starmark.ui.MiuixHostLayout
import dev.starmark.starmark.ui.ThumbnailCache
import dev.starmark.starmark.xiaomi.XiaomiFilterBlur
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine

/** Composition root. Engine resources follow the engine, Android callbacks follow the Activity. */
class MainActivity : FlutterFragmentActivity() {
    private companion object {
        const val PICK_DOCUMENT = 4201
        val launchUpdate = LaunchUpdateGate()
    }

    private lateinit var host: MiuixHostLayout
    private lateinit var surface: EditorSurface
    private val incomingShares by lazy { IncomingShares(this) }
    private val transfers: TransferHost = TransferHost(
        this,
        canOpenInstaller = ::canOpenInstaller,
        stopBatch = ::cancelBatch,
    )
    internal val editor: EditorChannel = EditorChannel(
        launchUpdate, { UpdateDownloads.active }, transfers::command, transfers::updateBatch,
    )
    internal lateinit var services: NativeServicesChannel
        private set

    private fun canOpenInstaller() = !isFinishing && !isDestroyed && canInstall(editor.snapshots.value)
    private fun cancelBatch() = editor.command("batch.cancel", emptyMap())

    override fun provideRootLayout(context: Context): FrameLayout =
        MiuixHostLayout(context).also { host = it }

    override fun getRenderMode(): RenderMode = RenderMode.texture

    // FlutterFragmentActivity forwards this directly to Flutter, bypassing the
    // native Compose BackHandlers that own our pages and editor sheets.
    @Deprecated("Legacy key Back bridge; predictive Back uses the same dispatcher")
    override fun onBackPressed() = onBackPressedDispatcher.onBackPressed()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        surface = EditorSurface(this, host, editor::command, XiaomiFilterBlur::isAvailable, editor::present)
        surface.install(editor.snapshots, UpdateDownloads.overlay)
        if (savedInstanceState != null) {
            transfers.restore(savedInstanceState)
            incomingShares.restore(savedInstanceState)
            if (incomingShares.first != null) editor.shareAvailable()
        } else if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            receiveIntent(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveIntent(intent)
    }

    private fun receiveIntent(intent: Intent) {
        transfers.open(intent)
        if (incomingShares.receive(intent)) editor.shareAvailable()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        transfers.save(outState)
        incomingShares.save(outState)
    }

    override fun onPostResume() {
        super.onPostResume()
        transfers.resume()
        surface.resume()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) ThumbnailCache.clear()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && ::surface.isInitialized) surface.restoreBars()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        editor.attach(messenger)
        services = NativeServicesChannel(
            applicationContext, messenger, flutterEngine.renderer, incomingShares,
            photoIntent = ::photoIntent,
            launch = { startActivityForResult(it, PICK_DOCUMENT) },
            importProgress = editor::importProgress,
        )
    }

    private fun photoIntent(multiple: Boolean): Intent {
        XiaomiGalleryPicker.resolve(this, multiple)?.let { return it }
        val settings = editor.snapshots.value["settings"] as? Map<*, *>
        return Intent(this, AlbumPickerActivity::class.java).apply {
            putExtra(AlbumPickerActivity.EXTRA_MULTIPLE, multiple)
            putExtra(AlbumPickerActivity.EXTRA_THEME, settings?.get("theme") as? String ?: "system")
            putExtra(AlbumPickerActivity.EXTRA_REDUCE_MOTION, settings?.get("reduceMotion") == true)
        }
    }

    @Deprecated("Legacy activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PICK_DOCUMENT && ::services.isInitialized) services.picker.onResult(resultCode, data)
    }

    override fun onPause() {
        transfers.pause()
        if (::services.isInitialized) services.pause()
        super.onPause()
    }

    override fun onUserLeaveHint() {
        transfers.leaving()
        super.onUserLeaveHint()
    }

    private fun detachChannels() {
        if (::services.isInitialized) services.close()
        editor.detach()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        detachChannels()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        transfers.destroy()
        detachChannels()
        super.onDestroy()
    }

    fun uiSnapshotForTest(): Map<*, *> = UpdateDownloads.overlay.value?.let {
        editor.snapshots.value + mapOf("appUpdate" to it)
    } ?: editor.snapshots.value

    fun canvasBoundsForTest(): android.graphics.Rect? = host.canvasBounds()
}
