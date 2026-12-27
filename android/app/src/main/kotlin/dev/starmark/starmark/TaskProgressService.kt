package dev.starmark.starmark

import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import java.util.UUID

// All task state changes are serialized on the main thread. One service per kind
// means one foreground notification can never displace the other.
internal class TaskProgress(
    val id: Int,
    private val cancel: () -> Unit,
) {
    companion object {
        const val OPEN_UPDATE = "dev.starmark.OPEN_UPDATE"
        const val OPEN_BATCH = "dev.starmark.OPEN_BATCH"
        const val CANCEL = "dev.starmark.CANCEL_TASK"
        private val active = mutableMapOf<Int, TaskProgress>()
        fun current(id: Int) = active[id]
    }

    val token = UUID.randomUUID().toString()
    private val component = if (id == TaskNotifications.UPDATE_ID) UpdateProgressService::class.java
        else BatchProgressService::class.java
    private var service: TaskProgressService? = null
    private var starting = false
    private var onStarted: ((Boolean) -> Unit)? = null
    private var stopped = false
    var done = 0L
        private set
    var total = -1L
        private set

    // Use the installed variant's own explicit launcher component. Do not depend on the editor class.
    private var launcherComponent: android.content.ComponentName? = null
    private fun launcher(context: Context): Intent {
        val launcher = launcherComponent ?: requireNotNull(
            context.packageManager.getLaunchIntentForPackage(context.packageName)?.component
        ).also {
            require(it.packageName == context.packageName)
            launcherComponent = it
        }
        return Intent().setComponent(launcher)
    }

    fun open(context: Context): PendingIntent = PendingIntent.getActivity(
        context, id, launcher(context)
            .setAction(if (id == TaskNotifications.UPDATE_ID) OPEN_UPDATE else OPEN_BATCH)
            .putExtra("token", token)
            .setIdentifier(token)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun intent(context: Context) = Intent(context, component).putExtra("token", token)
    fun stopAction(context: Context): PendingIntent = PendingIntent.getService(
        context, id, intent(context).setAction(CANCEL).setIdentifier(token), PendingIntent.FLAG_IMMUTABLE,
    )

    fun progress(completed: Long, count: Long) {
        if (stopped || (done == completed && total == count)) return
        done = completed
        total = count
        service?.refresh(this)
    }

    fun start(context: Context, callback: ((Boolean) -> Unit)? = null) {
        if (stopped) return
        if (service != null) {
            callback?.invoke(true)
            return
        }
        if (callback != null) onStarted = callback
        if (starting) return
        starting = true
        active[id] = this
        try {
            context.startForegroundService(intent(context))
        } catch (_: RuntimeException) {
            attached(null)
        }
    }

    fun attached(value: TaskProgressService?) {
        starting = false
        service = value
        if (value == null) active.remove(id, this)
        val callback = onStarted
        onStarted = null
        callback?.invoke(value != null)
    }

    fun requestCancel() {
        if (!stopped) cancel()
    }

    fun finish(message: String?) {
        if (stopped) return
        stopped = true
        active.remove(id, this)
        onStarted = null
        val running = service ?: return
        service = null
        running.close(this)
        if (message != null) runCatching { TaskNotifications.finish(running, id, message, open(running)) }
    }
}

internal class UpdateProgressService : TaskProgressService(TaskNotifications.UPDATE_ID)
internal class BatchProgressService : TaskProgressService(TaskNotifications.BATCH_ID)

internal abstract class TaskProgressService(private val id: Int) : Service() {
    private var task: TaskProgress? = null
    private var lastPost = 0L
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val current = TaskProgress.current(id)
        if (current != null && current.token == intent?.getStringExtra("token")) {
            if (intent.action == TaskProgress.CANCEL) {
                current.requestCancel()
            } else if (task !== current) {
                try {
                    TaskNotifications.prepare(this)
                    val type = if (id == TaskNotifications.BATCH_ID && Build.VERSION.SDK_INT >= 35)
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING else ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                    startForeground(id, notification(current), type)
                    task = current
                    lastPost = SystemClock.elapsedRealtime()
                    // Keep photo encoding and network I/O progressing while the screen is off.
                    wakeLock = getSystemService(PowerManager::class.java)
                        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "StarMark:task-$id")
                        .apply { acquire(60 * 60 * 1000L) }
                    current.attached(this)
                } catch (_: RuntimeException) {
                    close(current)
                    current.attached(null)
                }
            }
        }
        if (task == null) stopSelfResult(startId)
        return START_NOT_STICKY
    }

    private fun notification(job: TaskProgress) = TaskNotifications.progress(
        this, id, job.done, job.total, job.open(this), job.stopAction(this),
    )

    fun refresh(job: TaskProgress) {
        val now = SystemClock.elapsedRealtime()
        // Frequent shade rebinds can interrupt a tap on the notification action.
        if (job !== task || (now - lastPost < 1250 && job.done != job.total)) return
        lastPost = now
        runCatching { getSystemService(NotificationManager::class.java).notify(id, notification(job)) }
    }

    private fun releaseLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    fun close(job: TaskProgress) {
        if (job !== task) return
        releaseLock()
        task = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        task?.let {
            it.requestCancel()
            it.finish(if (id == TaskNotifications.UPDATE_ID) "后台下载超时，请重新下载" else "后台导出超时，已停止后续照片")
        }
        stopSelf()
    }

    override fun onDestroy() {
        releaseLock()
        task?.attached(null)
        task = null
        super.onDestroy()
    }
}
