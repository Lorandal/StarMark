package dev.starmark.starmark.bridge

import dev.starmark.starmark.MotionExportException
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/** One serial lane for imports, exports and preview inspection. Each result is completed exactly once. */
internal class NativeWorkQueue(
    private val main: Executor,
    private val worker: ExecutorService = Executors.newSingleThreadExecutor(),
) : AutoCloseable {
    val executor: Executor get() = worker
    private val pending = mutableSetOf<MethodChannel.Result>()
    private var closed = false

    fun background(result: MethodChannel.Result, work: () -> Any?) {
        synchronized(pending) {
            if (closed) return cancel(result)
            pending.add(result)
        }
        try {
            worker.execute {
                try {
                    val value = work()
                    complete(result) { result.success(value) }
                } catch (_: OutOfMemoryError) {
                    complete(result) { result.error("memory", "处理照片时可用内存不足，请关闭其他应用后重试", null) }
                } catch (e: Exception) {
                    // PhotoContainers may wrap the encoder's exception when embedding the original.
                    val motion = (e as? MotionExportException) ?: (e.cause as? MotionExportException)
                    complete(result) {
                        if (motion != null) result.error("motion_export", motion.message, null)
                        else result.error("native", e.message ?: "图片操作失败", null)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            complete(result) { cancel(result) }
        }
    }

    private fun complete(result: MethodChannel.Result, deliver: () -> Unit) {
        main.execute {
            if (synchronized(pending) { pending.remove(result) }) deliver()
        }
    }

    private fun cancel(result: MethodChannel.Result) = result.error("cancelled", "编辑器已关闭", null)

    override fun close() {
        val abandoned = synchronized(pending) {
            if (closed) return
            closed = true
            pending.toList().also { pending.clear() }
        }
        worker.shutdownNow()
        abandoned.forEach(::cancel)
    }
}
