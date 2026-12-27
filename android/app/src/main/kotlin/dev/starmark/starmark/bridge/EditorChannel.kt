package dev.starmark.starmark.bridge

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/** UI protocol endpoint. All calls and state transitions run on the main thread. */
internal class EditorChannel(
    private val launch: LaunchUpdateGate,
    private val downloadActive: () -> Boolean,
    private val intercept: (String) -> Boolean,
    private val onSnapshot: (Map<*, *>) -> Unit,
) {
    private val state = MutableStateFlow<Map<*, *>>(emptyMap<Any, Any>())
    val snapshots: StateFlow<Map<*, *>> get() = state
    private var channel: MethodChannel? = null
    private var presentation: Pair<Int, Float>? = null
    private var sentPresentation: Pair<Int, Float>? = null

    fun attach(messenger: BinaryMessenger) {
        val endpoint = MethodChannel(messenger, "dev.starmark/ui")
        channel = endpoint
        endpoint.setMethodCallHandler { call, result ->
            if (call.method != "state") return@setMethodCallHandler result.notImplemented()
            when (val decoded = EditorSnapshot.decode(state.value, call.arguments)) {
                EditorSnapshot.InvalidVersion -> result.error("protocol", "不支持的界面协议", null)
                EditorSnapshot.NeedFullState -> result.success(false)
                is EditorSnapshot.Accepted -> {
                    state.value = decoded.value
                    onSnapshot(decoded.value)
                    result.success(true)
                    flushPresentation()
                    if (launch.shouldCheck(decoded.value, downloadActive())) {
                        command("app.checkUpdateOnLaunch", emptyMap())
                    }
                }
            }
        }
    }

    fun present(background: Int, horizontalBias: Float) {
        presentation = background to horizontalBias
        flushPresentation()
    }

    private fun flushPresentation() {
        val endpoint = channel ?: return
        val frame = presentation ?: return
        if (state.value.isEmpty() || frame == sentPresentation) return
        sentPresentation = frame
        endpoint.invokeMethod("canvas.presentation", mapOf("background" to frame.first, "horizontalBias" to frame.second))
    }

    fun command(action: String, args: Map<String, Any?>) {
        if (intercept(action)) return
        val endpoint = channel ?: return
        val payload = args + mapOf("version" to EditorSnapshot.VERSION, "action" to action)
        endpoint.invokeMethod("command", payload, object : MethodChannel.Result {
            override fun success(result: Any?) = Unit
            override fun notImplemented() = showError("编辑引擎尚未就绪，请稍候")
            override fun error(code: String, message: String?, details: Any?) = showError(message ?: "操作失败")

            private fun showError(message: String) {
                if (channel === endpoint) {
                    state.value = state.value + mapOf("message" to message, "messageId" to System.nanoTime())
                }
            }
        })
    }

    fun shareAvailable() {
        channel?.invokeMethod("share.available", null)
    }

    fun importProgress(phase: String) {
        channel?.invokeMethod("import.progress", phase)
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        sentPresentation = null
    }
}
