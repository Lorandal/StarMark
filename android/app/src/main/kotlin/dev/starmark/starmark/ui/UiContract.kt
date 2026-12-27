package dev.starmark.starmark.ui

/** Flutter snapshot access and command encoding shared by Compose and the host. */
internal typealias UiCommand = (String, Map<String, Any?>) -> Unit
internal fun Map<*, *>.obj(key: String): Map<*, *> = this[key] as? Map<*, *> ?: emptyMap<Any, Any>()
internal fun Map<*, *>.rows(key: String): List<Map<*, *>> = (this[key] as? List<*>)?.mapNotNull { it as? Map<*, *> }.orEmpty()
internal fun Map<*, *>.text(key: String, fallback: String = ""): String = this[key]?.toString() ?: fallback
internal fun Map<*, *>.flag(key: String, fallback: Boolean = false): Boolean = this[key] as? Boolean ?: fallback
internal fun Map<*, *>.number(key: String, fallback: Float = 0f): Float = (this[key] as? Number)?.toFloat() ?: fallback
internal fun Map<*, *>.integer(key: String, fallback: Int = 0): Int = (this[key] as? Number)?.toInt() ?: fallback
internal fun Map<*, *>.longNumber(key: String, fallback: Long = 0): Long = (this[key] as? Number)?.toLong() ?: fallback
internal fun UiCommand.send(action: String, vararg args: Pair<String, Any?>) = invoke(action, mapOf(*args))
internal fun UiCommand.patch(label: String, vararg fields: Pair<String, Any?>) = send("document.apply", "patch" to mapOf(*fields), "label" to label)
internal fun Map<*, *>.stringKeys(): Map<String, Any?> = entries.associate { it.key.toString() to it.value }
