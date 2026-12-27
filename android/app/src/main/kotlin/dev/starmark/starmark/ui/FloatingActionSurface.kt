package dev.starmark.starmark.ui

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Both libraries use the same interrupted/reversed FileExplorer motion. */
@Composable
internal fun rememberBottomBarFrame(actions: Boolean, visible: Boolean): BottomBarFrame {
    val effects = LocalStarMarkEffects.current
    val motion = remember { BottomBarMotion(actions, visible) }
    var frame by remember { mutableStateOf(motion.frame) }
    LaunchedEffect(actions, visible, effects.reduceMotion, effects.durationScale) {
        motion.retarget(actions, visible, immediate = effects.reduceMotion)
        frame = motion.frame
        runMotionFrames(effects.durationScale, { motion.running }) { seconds ->
            motion.step(seconds)
            frame = motion.frame
        }
    }
    return frame
}

@Composable
internal fun FloatingActionSurface(frame: BottomBarFrame, width: Dp, height: Dp, radius: Dp,
    showActions: Boolean, enabled: Boolean, visible: Boolean, tagPrefix: String,
    content: @Composable (Boolean) -> Unit) {
    if (frame.actionsAlpha <= 0f) return
    val interactive = enabled && visible && showActions && frame.actionsAlpha >= .99f
    val effects = LocalStarMarkEffects.current
    ChromeSurface(
        modifier = Modifier.width(width).height(height)
            .testTag(if (showActions) "$tagPrefix.container" else "$tagPrefix.outgoing")
            .graphicsLayer {
                compositingStrategy = CompositingStrategy.ModulateAlpha
                alpha = frame.actionsAlpha
                translationY = frame.actionsOffsetDp.dp.toPx()
            },
        cornerRadius = radius, cornerKind = navigationCornerKind(LocalDensity.current.fontScale), role = ChromeMaterialRole.Navigation,
        shadowElevation = if (effects.glass) 8.dp else 0.dp,
    ) {
        MiuiSelfBlurHost(radius = 50f * (1f - frame.actionsAlpha), accessible = interactive,
            modifier = Modifier.fillMaxSize().testTag("$tagPrefix.actionsSurface")
                .then(if (interactive) Modifier else Modifier.clearAndSetSemantics {})) { content(interactive) }
    }
}
