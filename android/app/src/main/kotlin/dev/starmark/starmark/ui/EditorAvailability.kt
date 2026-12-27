package dev.starmark.starmark.ui

internal fun Map<*, *>.editable(): Boolean = !flag("busy") && !obj("batch").flag("running")

internal fun nativeStyleChoicesAvailable(native: Map<*, *>, glassSupported: Boolean): Boolean =
    native.flag("canChooseStyle") && (native.rows("backgrounds").count { !it.flag("glass") || glassSupported } > 1 ||
        native.rows("patterns").any { it.rows("options").size > 1 })
