package dev.starmark.starmark.bridge

import dev.starmark.starmark.DownloadListener
import dev.starmark.starmark.TaskNotifications
import dev.starmark.starmark.TaskProgress
import dev.starmark.starmark.UpdateDownloads
import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.ComponentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import dev.starmark.starmark.updates.UpdatePackage
import kotlinx.coroutines.launch

/** Activity-bound commands. No permission prompt on startup or ordinary saves. */
internal class TransferHost(
    private val activity: ComponentActivity,
    private val canOpenInstaller: () -> Boolean,
    private val stopBatch: () -> Unit,
) : DownloadListener {
    private var batch: TaskProgress? = null
    private var permissionTask: TaskProgress? = null
    private val permission = activity.registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        val task = permissionTask ?: return@registerForActivityResult
        permissionTask = null
        if (it && TaskNotifications.allowed(activity, task.id)) startBackground(task)
        else if (isCurrent(task)) message("通知未开启，可在应用内查看进度")
    }

    private var pendingInstall: String? = null
    private var waitingForAccess: String? = null
    private val access = activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        val version = waitingForAccess ?: return@registerForActivityResult
        waitingForAccess = null
        // Settings does not report the grant via resultCode. Never loop on denial.
        if (activity.packageManager.canRequestPackageInstalls()) onDownloadReady(version)
    }

    fun save(bundle: Bundle) {
        bundle.putString("update.access", waitingForAccess)
        bundle.putString("update.pending", pendingInstall)
    }

    fun restore(bundle: Bundle) {
        waitingForAccess = bundle.getString("update.access")
        pendingInstall = bundle.getString("update.pending")
        if (waitingForAccess != null || pendingInstall != null) UpdateDownloads.show(activity)
    }

    fun resume() {
        UpdateDownloads.resume(this)
        activity.window.decorView.post { tryInstall() }
    }

    fun pause() = UpdateDownloads.pause(this)

    override fun onDownloadReady(version: String) {
        pendingInstall = version
        tryInstall()
    }

    private fun tryInstall() {
        val version = pendingInstall ?: return
        if (!canOpenInstaller() || !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
        pendingInstall = null
        if (version != UpdateDownloads.readyVersion) return
        activity.lifecycleScope.launch {
            UpdateDownloads.install(activity.applicationContext) { requestedVersion ->
                if (!canOpenInstaller() || !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                    pendingInstall = requestedVersion
                    false
                } else {
                    UpdatePackage.install(activity, requestedVersion) { intent ->
                        waitingForAccess = requestedVersion
                        access.launch(intent)
                    }
                }
            }
        }
    }

    fun updateBatch(snapshot: Map<*, *>) {
        tryInstall()
        val data = snapshot["batch"] as? Map<*, *> ?: return
        if (data["running"] != true) {
            val finished = batch ?: return
            batch = null
            finished.finish(data["resultMessage"] as? String ?: "导出已结束")
            return
        }
        val current = batch ?: TaskProgress(TaskNotifications.BATCH_ID, stopBatch).also {
            TaskNotifications.clearResult(activity, it.id)
            batch = it
        }
        current.progress((data["completed"] as? Number)?.toLong() ?: 0,
            (data["total"] as? Number)?.toLong() ?: -1)
    }

    fun command(name: String): Boolean {
        when (name) {
            "batch.background" -> batch?.let(::background)
            "update.background" -> UpdateDownloads.job?.let(::background)
            "update.cancel" -> UpdateDownloads.cancel()
            "update.retry" -> UpdateDownloads.retry(activity)
            "update.install" -> UpdateDownloads.readyVersion?.let(::onDownloadReady)
            "update.show" -> UpdateDownloads.show(activity)
            "update.hide" -> {
                pendingInstall = null
                UpdateDownloads.hide()
            }
            else -> return false
        }
        return true
    }

    fun open(intent: Intent) {
        if (intent.action == TaskProgress.OPEN_UPDATE) {
            UpdateDownloads.openNotification(activity, intent.getStringExtra("token"))?.let(::onDownloadReady)
        }
        // The original singleTask activity retains the current batch, editor
        // and scroll position when launched from the export notification.
    }

    private fun message(text: String) = Toast.makeText(activity, text, Toast.LENGTH_SHORT).show()

    private fun background(task: TaskProgress) {
        if (permissionTask != null) return
        TaskNotifications.prepare(activity)
        when {
            TaskNotifications.allowed(activity, task.id) -> startBackground(task)
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED -> {
                permissionTask = task
                permission.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
            else -> message("请在系统设置中开启进度通知")
        }
    }

    private fun isCurrent(task: TaskProgress) = (task === batch || task === UpdateDownloads.job) &&
        !activity.isDestroyed && !activity.isFinishing

    private fun startBackground(task: TaskProgress) {
        if (!isCurrent(task)) return
        task.start(activity.applicationContext) { started ->
            if (!isCurrent(task)) return@start
            if (!started) {
                message("无法启动后台任务，已继续在应用内处理")
            } else if (task === batch) {
                if (activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
                    activity.moveTaskToBack(true)
                }
            } else {
                UpdateDownloads.hide()
            }
        }
    }

    fun leaving() {
        // User pressed Home rather than the explicit in-app background button.
        if (permissionTask != null) return
        val tasks = listOfNotNull(batch, UpdateDownloads.job)
        if (tasks.isEmpty()) return
        TaskNotifications.prepare(activity)
        for (task in tasks) task.start(activity.applicationContext)
    }

    fun destroy() {
        pause()
        permissionTask = null
        batch?.finish("导出中断，请在批量编辑中查看已保存的照片")
        batch = null
    }
}
