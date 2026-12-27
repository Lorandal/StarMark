package dev.starmark.starmark.bridge

/** A delta never mutates the last accepted snapshot. Missing dictionaries request a full resend. */
internal sealed interface EditorSnapshot {
    data class Accepted(val value: Map<*, *>) : EditorSnapshot
    object InvalidVersion : EditorSnapshot
    object NeedFullState : EditorSnapshot

    companion object {
        const val VERSION = 1

        fun decode(previous: Map<*, *>, payload: Any?): EditorSnapshot {
            val next = (payload as? Map<*, *>)?.takeIf { it["version"] == VERSION }
                ?.toMutableMap() ?: return InvalidVersion
            for ((flag, key) in listOf("reuseModels" to "models", "reuseStyles" to "styles")) {
                if (next[flag] != true) continue
                if (!previous.containsKey(key)) return NeedFullState
                next[key] = previous[key]
            }
            return Accepted(next)
        }
    }
}

/** Once per app process. A running download also consumes the first eligible launch. */
internal class LaunchUpdateGate {
    private var pending = true

    fun shouldCheck(state: Map<*, *>, downloadActive: Boolean): Boolean {
        if (!pending || state["ready"] != true || state["busy"] == true) return false
        pending = false
        return !downloadActive
    }
}

internal fun canInstall(snapshot: Map<*, *>) =
    snapshot["ready"] == true && snapshot["busy"] != true &&
        (snapshot["batch"] as? Map<*, *>)?.get("running") != true
