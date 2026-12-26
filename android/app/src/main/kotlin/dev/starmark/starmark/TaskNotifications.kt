package dev.starmark.starmark

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import java.util.Locale

/** Only user-started downloads and photo exports should use these ongoing notifications. */
internal object TaskNotifications {
    const val UPDATE_ID = 4120
    const val BATCH_ID = 4130

    private enum class Task(val channel: String, val label: String, val title: String, val action: String) {
        UPDATE("update_download", "更新下载", "正在下载更新", "取消下载"),
        BATCH("batch_export", "批量导出", "正在批量导出", "停止后续照片"),
    }

    private fun task(id: Int) = when (id) {
        UPDATE_ID -> Task.UPDATE
        BATCH_ID -> Task.BATCH
        else -> error("Unknown task ID $id")
    }

    // Removing the service notification must not remove the final status.
    internal fun resultId(id: Int) = id + 1

    fun prepare(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannels(Task.entries.map { task ->
            NotificationChannel(task.channel, task.label, NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
        })
    }

    fun allowed(context: Context, id: Int): Boolean {
        if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            return false
        }
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        val channel = manager.getNotificationChannel(task(id).channel) ?: return false
        return manager.areNotificationsEnabled() && channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    internal data class Progress(val text: String, val percent: Int?)

    internal fun describe(id: Int, done: Long, total: Long): Progress {
        val count = done.coerceAtLeast(0)
        if (total <= 0) {
            return Progress(if (id == UPDATE_ID) "已下载 ${bytes(count)}" else "已导出 $count 张", null)
        }
        val completed = count.coerceAtMost(total)
        // Download sizes can exceed Int.MAX_VALUE. Never display 100% before the last byte.
        val percent = if (completed == total) 100 else (completed * 100.0 / total).toInt().coerceAtMost(99)
        val text = if (id == UPDATE_ID) {
            "$percent% · ${bytes(completed)} / ${bytes(total)}"
        } else {
            "$completed / $total 张"
        }
        return Progress(text, percent)
    }

    private fun bytes(value: Long) = when {
        value < 1_000 -> "$value B"
        value < 1_000_000 -> String.format(Locale.ROOT, "%.1f KB", value / 1_000.0)
        else -> String.format(Locale.ROOT, "%.1f MB", value / 1_000_000.0)
    }

    private fun builder(context: Context, task: Task, open: PendingIntent) =
        Notification.Builder(context, task.channel)
            .setSmallIcon(R.drawable.ic_starmark_task)
            .setContentIntent(open)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)

    /** Always build a valid foreground notification, even when the system hides it. */
    fun progress(
        context: Context,
        id: Int,
        done: Long,
        total: Long,
        open: PendingIntent,
        cancel: PendingIntent,
    ): Notification {
        val task = task(id)
        val (text, percent) = describe(id, done, total)
        val builder = builder(context, task, open)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentTitle(task.title)
            .setContentText(text)
            .setOngoing(true)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(Notification.Action.Builder(null, task.action, cancel).build())

        if (Build.VERSION.SDK_INT >= 36) {
            val manager = context.getSystemService(NotificationManager::class.java)
            val promoted = try {
                manager != null && manager.canPostPromotedNotifications() &&
                    (manager.getNotificationChannel(task.channel)?.importance ?: 0) > NotificationManager.IMPORTANCE_MIN
            } catch (_: SecurityException) {
                false
            }
            if (promoted) {
                val style = Notification.ProgressStyle()
                if (percent == null) style.setProgressIndeterminate(true)
                else {
                    style.setProgress(percent)
                    builder.setShortCriticalText("$percent%")
                }
                // The builder setter arrived in 36.1. Set the documented request
                // extra directly so the original Android 16 release works too.
                builder.extras.putBoolean("android.requestPromotedOngoing", true)
                return builder.setStyle(style).build()
            }
        }
        return builder.setProgress(100, percent ?: 0, percent == null).build()
    }

    @SuppressLint("MissingPermission") // checked in allowed(), also handle revocation between check and post
    fun finish(context: Context, id: Int, message: String, open: PendingIntent) {
        if (!allowed(context, id)) return
        val task = task(id)
        val notification = builder(context, task, open)
            .setCategory(Notification.CATEGORY_STATUS)
            .setContentTitle(task.label)
            .setContentText(message)
            .setStyle(Notification.BigTextStyle().bigText(message))
            .setAutoCancel(true)
            .build()
        try {
            context.getSystemService(NotificationManager::class.java)?.notify(resultId(id), notification)
        } catch (_: SecurityException) {
            // A denied notification must not turn a completed task into a failure.
        }
    }

    fun clearResult(context: Context, id: Int) {
        context.getSystemService(NotificationManager::class.java)?.cancel(resultId(id))
    }
}
