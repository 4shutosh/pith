package dev.pith.android.ui.screens.settings

import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.ui.unit.IntOffset

private val EmphasizedEasing = CubicBezierEasing(0.2f, 0f, 0f, 1f)
private const val SLIDE_MS = 380
private const val FADE_MS = 220
private const val UNDERLAY_SHIFT = 4

private fun slideSpec() = tween<IntOffset>(SLIDE_MS, easing = EmphasizedEasing)

fun settingsPageTransition(isForward: Boolean): ContentTransform =
    if (isForward) {
        ContentTransform(
            targetContentEnter = slideInHorizontally(slideSpec()) { it },
            initialContentExit = slideOutHorizontally(slideSpec()) { -it / UNDERLAY_SHIFT } +
                fadeOut(tween(FADE_MS)),
            targetContentZIndex = 1f
        )
    } else {
        ContentTransform(
            targetContentEnter = slideInHorizontally(slideSpec()) { -it / UNDERLAY_SHIFT } +
                fadeIn(tween(FADE_MS)),
            initialContentExit = slideOutHorizontally(slideSpec()) { it },
            targetContentZIndex = -1f
        )
    }
