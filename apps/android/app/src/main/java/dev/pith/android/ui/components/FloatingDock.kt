package dev.pith.android.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.Crossfade
import androidx.compose.material3.Icon
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.JournalEditorialIcon
import dev.pith.android.icons.LibraryEditorialIcon
import dev.pith.android.icons.LineIcons
import dev.pith.android.icons.PenEditorialIcon
import dev.pith.android.icons.TasksEditorialIcon
import dev.pith.android.model.MainTab
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

private val CollapsedSlotWidth = 66.dp
private val ExpandedSlotWidth = 136.dp
private val DockPadding = 6.dp
private val DockHeight = 68.dp

@Composable
fun FloatingDockCluster(
    activeTab: MainTab,
    hasInProgressTasks: Boolean,
    syncState: SyncIndicatorState,
    onSelectTab: (MainTab) -> Unit,
    onWriteClick: () -> Unit,
    modifier: Modifier = Modifier,
    isAddTask: Boolean = false
) {
    val colors = PithTheme.colors
    val density = LocalDensity.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()

    val tabs = MainTab.entries
    val collapsedPx = with(density) { CollapsedSlotWidth.toPx() }
    val expandedPx = with(density) { ExpandedSlotWidth.toPx() }
    val dockPaddingPx = with(density) { DockPadding.toPx() }
    val innerWidthDp = CollapsedSlotWidth * (tabs.size - 1) + ExpandedSlotWidth
    val totalWidthDp = innerWidthDp + DockPadding * 2

    val currentTab by rememberUpdatedState(activeTab)
    val currentOnSelect by rememberUpdatedState(onSelectTab)

    val scrubPos = remember { Animatable(tabs.indexOf(activeTab).toFloat()) }
    var isScrubbing by remember { mutableStateOf(false) }

    LaunchedEffect(activeTab, isScrubbing) {
        if (!isScrubbing) {
            scrubPos.animateTo(
                targetValue = tabs.indexOf(activeTab).toFloat(),
                animationSpec = tween(
                    durationMillis = 220,
                    easing = FastOutSlowInEasing
                )
            )
        }
    }

    val pillScaleX by animateFloatAsState(
        targetValue = if (isScrubbing) 1.03f else 1f,
        animationSpec = spring(dampingRatio = Spring.DampingRatioNoBouncy, stiffness = 420f),
        label = "pillScaleX"
    )
    val pillScaleY by animateFloatAsState(
        targetValue = if (isScrubbing) 0.95f else 1f,
        animationSpec = spring(dampingRatio = Spring.DampingRatioNoBouncy, stiffness = 420f),
        label = "pillScaleY"
    )

    fun tabIndexForX(localX: Float, currentPos: Float): Int {
        var cursor = 0f
        for (i in tabs.indices) {
            val weight = (1f - abs(currentPos - i)).coerceIn(0f, 1f)
            val width = collapsedPx + (expandedPx - collapsedPx) * weight
            if (localX < cursor + width || i == tabs.lastIndex) {
                return i
            }
            cursor += width
        }
        return tabs.lastIndex
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            modifier = Modifier
                .width(totalWidthDp)
                .height(DockHeight)
                .shadow(elevation = 14.dp, shape = CircleShape, clip = false)
                .clip(CircleShape)
                .background(colors.dockBackground)
                .pointerInput(collapsedPx, expandedPx) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        isScrubbing = true

                        val downLocalX = (down.position.x - dockPaddingPx).coerceAtLeast(0f)
                        var lastIndex = tabIndexForX(downLocalX, scrubPos.value)
                        var dragMoved = false

                        while (true) {
                            val event = awaitPointerEvent()
                            val change = event.changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed) {
                                break
                            }
                            if (abs(change.position.x - down.position.x) > 8f) {
                                dragMoved = true
                            }
                            if (dragMoved) {
                                change.consume()
                                val localX = change.position.x - dockPaddingPx
                                val nextPos = ((localX - expandedPx / 2f) / collapsedPx)
                                    .coerceIn(0f, tabs.lastIndex.toFloat())
                                scope.launch { scrubPos.snapTo(nextPos) }

                                val hoveredIndex = nextPos.roundToInt().coerceIn(0, tabs.lastIndex)
                                if (hoveredIndex != lastIndex) {
                                    lastIndex = hoveredIndex
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    currentOnSelect(tabs[hoveredIndex])
                                }
                            }
                        }

                        if (!dragMoved && tabs[lastIndex] != currentTab) {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            currentOnSelect(tabs[lastIndex])
                        }

                        isScrubbing = false
                    }
                }
                .padding(DockPadding)
        ) {
            val pos = scrubPos.value
            val indicatorOffsetPx = (pos * collapsedPx).roundToInt()

            Box(
                modifier = Modifier
                    .offset { IntOffset(indicatorOffsetPx, 0) }
                    .width(ExpandedSlotWidth)
                    .fillMaxHeight()
                    .graphicsLayer {
                        scaleX = pillScaleX
                        scaleY = pillScaleY
                    }
                    .clip(CircleShape)
                    .background(colors.accentContainer)
            )

            Row(
                modifier = Modifier.fillMaxHeight(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                tabs.forEachIndexed { index, tab ->
                    val weight = (1f - abs(pos - index)).coerceIn(0f, 1f)
                    val slotWidth = CollapsedSlotWidth + (ExpandedSlotWidth - CollapsedSlotWidth) * weight
                    val labelAlpha = ((weight - 0.35f) / 0.65f).coerceIn(0f, 1f)
                    val tint = lerp(colors.textTertiary, colors.onAccentContainer, weight)
                    val iconScale = 0.96f + 0.10f * weight
                    val isActiveVisual = weight > 0.5f

                    Row(
                        modifier = Modifier
                            .width(slotWidth)
                            .fillMaxHeight(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center
                    ) {
                        Box(
                            modifier = Modifier.graphicsLayer {
                                scaleX = iconScale
                                scaleY = iconScale
                            }
                        ) {
                            when (tab) {
                                MainTab.JOURNAL -> JournalEditorialIcon(active = isActiveVisual, tint = tint, size = 23.dp)
                                MainTab.TASKS -> TasksEditorialIcon(active = isActiveVisual, tint = tint, size = 23.dp)
                                MainTab.LIBRARY -> LibraryEditorialIcon(active = isActiveVisual, tint = tint, size = 23.dp)
                            }
                            if (tab == MainTab.TASKS && hasInProgressTasks && weight < 0.3f) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .offset(x = 2.dp, y = (-2).dp)
                                        .size(6.dp)
                                        .clip(CircleShape)
                                        .background(colors.accent)
                                )
                            }
                        }

                        Box(
                            modifier = Modifier
                                .clipToBounds()
                                .layout { measurable, constraints ->
                                    val placeable = measurable.measure(constraints.copy(minWidth = 0))
                                    val animatedW = (placeable.width * weight).roundToInt()
                                    layout(animatedW, placeable.height) {
                                        if (animatedW > 0) {
                                            placeable.placeRelative(0, 0)
                                        }
                                    }
                                }
                        ) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Spacer(modifier = Modifier.width(8.dp))
                                Text(
                                    text = tab.label,
                                    fontFamily = InterFontFamily,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = tint,
                                    maxLines = 1,
                                    softWrap = false,
                                    modifier = Modifier.alpha(labelAlpha)
                                )
                            }
                        }
                    }
                }
            }
        }

        Spacer(modifier = Modifier.width(10.dp))

        CircleMorphWriteFab(
            syncState = syncState,
            onClick = onWriteClick,
            isAddTask = isAddTask
        )
    }
}

@Composable
fun CircleMorphWriteFab(
    syncState: SyncIndicatorState,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    isAddTask: Boolean = false
) {
    val colors = PithTheme.colors
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()

    val isSyncing = syncState == SyncIndicatorState.SYNCING
    val isError = syncState == SyncIndicatorState.ERROR

    val syncWeight by animateFloatAsState(
        targetValue = if (isSyncing) 1f else 0f,
        animationSpec = tween(durationMillis = 360, easing = FastOutSlowInEasing),
        label = "fabSyncWeight"
    )

    val phase: Float
    val writePhase: Float
    if (syncWeight > 0.001f) {
        val transition = rememberInfiniteTransition(label = "fabSyncDrift")
        phase = transition.animateFloat(
            initialValue = 0f,
            targetValue = (2.0 * PI).toFloat(),
            animationSpec = infiniteRepeatable(
                animation = tween(durationMillis = 3200, easing = LinearEasing),
                repeatMode = RepeatMode.Restart
            ),
            label = "fabSyncPhase"
        ).value
        writePhase = transition.animateFloat(
            initialValue = 0f,
            targetValue = (2.0 * PI).toFloat(),
            animationSpec = infiniteRepeatable(
                animation = tween(durationMillis = 1500, easing = LinearEasing),
                repeatMode = RepeatMode.Restart
            ),
            label = "fabWritePhase"
        ).value
    } else {
        phase = 0f
        writePhase = 0f
    }

    val baseCorner by animateDpAsState(
        targetValue = if (pressed) 20.dp else 34.dp,
        animationSpec = spring(dampingRatio = 0.68f, stiffness = 400f),
        label = "fabBaseCorner"
    )

    val driftA = (sin(phase) * 9f * syncWeight).dp
    val driftB = (cos(phase) * 8f * syncWeight).dp
    val shape = RoundedCornerShape(
        topStart = (baseCorner + driftA).coerceIn(16.dp, 46.dp),
        topEnd = (baseCorner - driftA).coerceIn(16.dp, 46.dp),
        bottomEnd = (baseCorner + driftB).coerceIn(16.dp, 46.dp),
        bottomStart = (baseCorner - driftB).coerceIn(16.dp, 46.dp)
    )

    val targetBg = if (isError) colors.surfaceContainerHighest else colors.accent
    val fabBackground by animateColorAsState(
        targetValue = targetBg,
        animationSpec = tween(durationMillis = 360, easing = FastOutSlowInEasing),
        label = "fabBgColor"
    )
    val iconTint by animateColorAsState(
        targetValue = if (isError) colors.textSecondary else colors.surface,
        animationSpec = tween(durationMillis = 360, easing = FastOutSlowInEasing),
        label = "fabIconTint"
    )

    val baseScale by animateFloatAsState(
        targetValue = if (pressed) 0.90f else 1f,
        animationSpec = spring(dampingRatio = 0.6f, stiffness = 500f),
        label = "fabScale"
    )

    Box(
        modifier = modifier
            .size(68.dp)
            .graphicsLayer {
                scaleX = baseScale
                scaleY = baseScale
            }
            .shadow(elevation = 12.dp, shape = shape, clip = false)
            .clip(shape)
            .background(fabBackground)
            .clickable(
                interactionSource = interaction,
                indication = null,
                onClick = onClick
            ),
        contentAlignment = Alignment.Center
    ) {
        Crossfade(targetState = isAddTask, label = "fabIcon") { addTask ->
            if (addTask) {
                Icon(
                    imageVector = LineIcons.Plus,
                    contentDescription = "New task",
                    tint = iconTint,
                    modifier = Modifier.size(26.dp)
                )
            } else {
                PenEditorialIcon(
                    tint = iconTint,
                    size = 24.dp,
                    syncWeight = syncWeight,
                    writePhase = writePhase,
                    isError = isError,
                    errorLineTint = colors.danger.copy(alpha = 0.85f)
                )
            }
        }
    }
}
