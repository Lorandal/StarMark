package dev.starmark.starmark

import android.content.Context
import android.content.Intent
import java.lang.ref.WeakReference
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import dev.starmark.starmark.updates.UpdatePackage
import dev.starmark.starmark.updates.isAllowedUpdateDownloadUrl
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean

/** Downloads belong to the process, never to a particular screen or Activity. */
internal object UpdateDownloads {
    private const val ID = TaskNotifications.UPDATE_ID
    private const val PREFS = "starmark.update"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private data class Offer(val url: String, val version: String)
    private data class State(
        val offer: Offer,
        val phase: String,
        val shown: Boolean = true,
        val done: Long = 0,
        val total: Long = -1,
        val error: String = "",
    )
    private var state by mutableStateOf<State?>(null)
    private var stopping: AtomicBoolean? = null
    var job: TaskProgress? = null
        private set
    val active get() = state != null
    val readyVersion get() = state?.takeIf { it.phase == "ready" }?.offer?.version

    private var foreground: WeakReference<TransferHost>? = null
    fun resume(host: TransferHost) { foreground = WeakReference(host) }
    fun pause(host: TransferHost) {
        if (foreground?.get() === host) foreground = null
    }

    fun openNotification(context: Context, token: String?): String? {
        // MainActivity is exported. A plain intent must never open install settings.
        if (token == null || context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString("token", null) != token) return null
        show(context)
        return readyVersion
    }

    fun merge(snapshot: Map<*, *>): Map<*, *> {
        val value = state ?: return snapshot
        return snapshot + mapOf("appUpdate" to mapOf(
            "available" to value.shown, "phase" to value.phase,
            "versionName" to value.offer.version, "done" to value.done,
            "total" to value.total, "error" to value.error,
        ))
    }

    fun start(context: Context, url: String, version: String) {
        require(isAllowedUpdateDownloadUrl(url) && version.isNotBlank()) { "请重新检查更新" }
        if (job != null || state?.phase == "installing") return
        val app = context.applicationContext
        val offer = Offer(url, version)
        val flag = AtomicBoolean()
        val current = TaskProgress(ID, ::cancel)
        stopping = flag
        job = current
        state = State(offer, "downloading")
        TaskNotifications.clearResult(app, ID)
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.edit().clear().putString("token", current.token).apply()
        scope.launch {
            var error: String? = null
            try {
                withContext(Dispatchers.IO) {
                    var last = 0L
                    if (UpdatePackage.verified(app, version) == null && !flag.get()) {
                        UpdatePackage.download(app, url, version, { done, total ->
                            val now = SystemClock.elapsedRealtime()
                            if (now - last >= 180 || done == total) {
                                last = now
                                scope.launch {
                                    if (job === current && !flag.get()) {
                                        state = state?.copy(done = done, total = total)
                                        current.progress(done, total)
                                    }
                                }
                            }
                        }, flag::get)
                    }
                }
            } catch (_: CancellationException) {
                flag.set(true)
            } catch (_: SecurityException) {
                error = "安装包校验失败，请重新下载"
            } catch (_: IOException) {
                error = "下载中断，请检查网络后重试"
            } catch (_: Exception) {
                error = "无法保存安装包，请检查可用空间后重试"
            }
            if (job !== current) return@launch
            job = null
            stopping = null
            val message = when {
                flag.get() -> {
                    state = null
                    null
                }
                error != null -> {
                    state = state?.copy(phase = "failed", error = error)
                    error
                }
                else -> {
                    prefs.edit().putString("url", url).putString("version", version)
                        .putString("from", BuildConfig.VERSION_NAME).apply()
                    state = state?.copy(phase = "ready")
                    "更新已下载，点按安装"
                }
            }
            current.finish(message)
            if (readyVersion == version && state?.shown == true) {
                foreground?.get()?.onDownloadReady(version)
            }
        }
    }

    fun cancel() {
        if (stopping?.compareAndSet(false, true) == true) state = state?.copy(phase = "cancelling")
    }

    fun retry(context: Context) {
        val s = state ?: return
        if (s.phase == "failed") start(context, s.offer.url, s.offer.version)
    }

    fun hide() {
        state = state?.takeUnless { it.phase == "failed" }?.copy(shown = false)
    }

    fun show(context: Context) {
        if (state == null) {
            // A finished notification may outlive the process. No URL or
            // installer instruction is ever read from the launcher intent.
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (prefs.getString("from", null) != BuildConfig.VERSION_NAME) return
            val url = prefs.getString("url", null) ?: return
            val version = prefs.getString("version", null) ?: return
            if (isAllowedUpdateDownloadUrl(url)) state = State(Offer(url, version), "ready")
        } else {
            state = state?.copy(shown = true)
        }
    }

    fun install(activity: MainActivity, requestAccess: (String, Intent) -> Unit) {
        val current = state?.takeIf { it.phase == "ready" && it.shown } ?: return
        state = current.copy(phase = "installing")
        activity.lifecycleScope.launch {
            try {
                val file = withContext(Dispatchers.IO) {
                    UpdatePackage.verified(activity.applicationContext, current.offer.version)
                }
                // Dismissing the card while the archive is being checked must
                // also dismiss the pending installer launch.
                if (state?.shown != true) return@launch
                if (file == null) {
                    activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
                    state = current.copy(phase = "failed", error = "安装包已失效，请重新下载")
                } else if (activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                    val version = current.offer.version
                    if (UpdatePackage.install(activity, version) { requestAccess(version, it) }) {
                        TaskNotifications.clearResult(activity, ID)
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                state = current.copy(phase = "failed", error = "无法打开系统安装器，请检查安装权限后重试")
            } finally {
                if (state?.phase == "installing") state = current.copy(shown = state?.shown == true)
            }
        }
    }
}
