package dev.pith.android.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import kotlinx.coroutines.delay
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.LineIcons
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.TaskCountsUi
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TaskStatusFilter
import dev.pith.android.model.TrackedTagUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

private val RowOuterCorner = 20.dp
private val RowInnerCorner = 6.dp
private val SwipeThreshold = 88.dp
private val SwipeLimit = 160.dp
private val PillAboveDock = 92.dp
private val PillAtBottom = 14.dp
private const val LOAD_MORE_AHEAD = 8
private const val SCROLL_HIDE_DELTA = 6f
private const val UNDO_VISIBLE_MS = 8_000L

class TaskActions(
    val onSelectTag: (String?) -> Unit,
    val onSelectStatus: (TaskStatusFilter) -> Unit,
    val onToggleDone: (TaskItemUi) -> Unit,
    val onCycle: (TaskItemUi) -> Unit,
    val onChooseStatus: (TaskItemUi) -> Unit,
    val onOpenPage: (String) -> Unit,
    val onLoadMore: () -> Unit,
    val onUndo: () -> Unit,
    val onDockHiddenChange: (Boolean) -> Unit,
    val onScrolledChange: (Boolean) -> Unit
)

@Composable
fun TasksScreen(
    trackedTags: List<TrackedTagUi>,
    tasks: List<TaskItemUi>,
    counts: TaskCountsUi,
    selectedTag: String?,
    statusFilter: TaskStatusFilter,
    hasMore: Boolean,
    isLoadingMore: Boolean,
    isDockHidden: Boolean,
    changeCount: Int,
    actions: TaskActions,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val listState = rememberLazyListState()
    val currentActions by rememberUpdatedState(actions)
    val isScrolled by remember { derivedStateOf { listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset > 8 } }

    LaunchedEffect(isScrolled) { currentActions.onScrolledChange(isScrolled) }
    LaunchedEffect(statusFilter, selectedTag) { listState.scrollToItem(0) }
    LaunchedEffect(listState, hasMore) {
        snapshotFlow { listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }
            .distinctUntilChanged()
            .collect { last -> if (hasMore && last >= listState.layoutInfo.totalItemsCount - LOAD_MORE_AHEAD) currentActions.onLoadMore() }
    }
    val hideOnScroll = remember {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (source != NestedScrollSource.UserInput) return Offset.Zero
                when {
                    available.y < -SCROLL_HIDE_DELTA -> currentActions.onDockHiddenChange(true)
                    available.y > SCROLL_HIDE_DELTA -> currentActions.onDockHiddenChange(false)
                }
                return Offset.Zero
            }
        }
    }

    Box(modifier = modifier.fillMaxSize()) {
        Column(modifier = Modifier.fillMaxSize()) {
            TagChips(trackedTags, selectedTag, actions.onSelectTag)
            if (tasks.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(top = 72.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Text("Nothing here", fontFamily = InterFontFamily, fontSize = 15.sp, color = colors.textTertiary)
                }
            } else {
                LazyColumn(
                    state = listState,
                    modifier = Modifier
                        .fillMaxSize()
                        .nestedScroll(hideOnScroll),
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 176.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    itemsIndexed(tasks, key = { _, task -> task.blockId }) { index, task ->
                        val top = if (index == 0) RowOuterCorner else RowInnerCorner
                        val bottom = if (index == tasks.lastIndex && !hasMore) RowOuterCorner else RowInnerCorner
                        TaskRow(
                            task = task,
                            showsState = statusFilter == TaskStatusFilter.ALL,
                            shape = RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom),
                            actions = actions,
                            modifier = Modifier.animateItem()
                        )
                    }
                    if (isLoadingMore) {
                        item(key = "loading") {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 16.dp),
                                contentAlignment = Alignment.Center
                            ) {
                                CircularProgressIndicator(color = colors.accent, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
                            }
                        }
                    }
                }
            }
        }

        Box(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .height(180.dp)
                .background(
                    Brush.verticalGradient(
                        listOf(Color.Transparent, colors.surface.copy(alpha = 0.85f), colors.surface)
                    )
                )
        )
        val pillBottom by animateDpAsState(
            if (isDockHidden) PillAtBottom else PillAboveDock,
            spring(dampingRatio = 0.8f, stiffness = 380f),
            label = "statusPillBottom"
        )
        var isUndoVisible by remember { mutableStateOf(false) }
        var seenChangeCount by remember { mutableIntStateOf(changeCount) }
        LaunchedEffect(changeCount) {
            val isNewChange = changeCount > seenChangeCount
            seenChangeCount = changeCount
            isUndoVisible = isNewChange
            if (isNewChange) {
                delay(UNDO_VISIBLE_MS)
                isUndoVisible = false
            }
        }
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(bottom = pillBottom),
            verticalAlignment = Alignment.CenterVertically
        ) {
            StatusPill(counts = counts, selected = statusFilter, onSelect = actions.onSelectStatus)
            AnimatedVisibility(
                visible = isUndoVisible,
                enter = fadeIn() + expandHorizontally(expandFrom = Alignment.Start),
                exit = fadeOut() + shrinkHorizontally(shrinkTowards = Alignment.Start)
            ) {
                Box(
                    modifier = Modifier
                        .padding(start = 8.dp)
                        .size(48.dp)
                        .shadow(10.dp, CircleShape, clip = false)
                        .clip(CircleShape)
                        .background(colors.surfaceContainerHigh)
                        .clickable(onClickLabel = "Undo") {
                            isUndoVisible = false
                            actions.onUndo()
                        }
                        .semantics { contentDescription = "Undo" },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(LineIcons.Undo, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(22.dp))
                }
            }
        }
    }
}

@Composable
private fun TagChips(trackedTags: List<TrackedTagUi>, selectedTag: String?, onSelect: (String?) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .selectableGroup()
            .padding(horizontal = 16.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        TagChip(label = "All", isSelected = selectedTag == null) { onSelect(null) }
        trackedTags.forEach { tag ->
            TagChip(label = "#${tag.name}", isSelected = selectedTag.equals(tag.name, ignoreCase = true)) { onSelect(tag.name) }
        }
    }
}

@Composable
private fun TagChip(label: String, isSelected: Boolean, onClick: () -> Unit) {
    val colors = PithTheme.colors
    val corner by animateDpAsState(if (isSelected) 17.dp else 10.dp, label = "tagChipCorner")
    val shape = RoundedCornerShape(corner)
    Row(
        modifier = Modifier
            .height(34.dp)
            .clip(shape)
            .background(if (isSelected) colors.accentContainer else Color.Transparent)
            .border(1.dp, if (isSelected) colors.accentContainer else colors.outlineVariant, shape)
            .selectable(selected = isSelected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        if (isSelected) {
            Icon(LineIcons.Check, contentDescription = null, tint = colors.onAccentContainer, modifier = Modifier.size(15.dp))
        }
        Text(
            text = label,
            fontFamily = InterFontFamily,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            color = if (isSelected) colors.onAccentContainer else colors.textSecondary
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TaskRow(
    task: TaskItemUi,
    showsState: Boolean,
    shape: RoundedCornerShape,
    actions: TaskActions,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val density = LocalDensity.current
    val haptics = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val offset = remember(task.blockId) { Animatable(0f) }
    val thresholdPx = with(density) { SwipeThreshold.toPx() }
    val limitPx = with(density) { SwipeLimit.toPx() }
    val isDone = task.state == TaskMarkState.DONE
    val progress = (offset.value / thresholdPx).coerceIn(0f, 1f)

    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (offset.value > 0f) colors.accentContainer else colors.surfaceContainer)
            .semantics {
                customActions = listOf(
                    CustomAccessibilityAction(if (isDone) "Mark not done" else "Mark done") { actions.onToggleDone(task); true },
                    CustomAccessibilityAction("Move to next status") { actions.onCycle(task); true },
                    CustomAccessibilityAction("Change status") { actions.onChooseStatus(task); true }
                )
            }
    ) {
        Icon(
            imageVector = LineIcons.Cycle,
            contentDescription = null,
            tint = colors.onAccentContainer,
            modifier = Modifier
                .align(Alignment.CenterStart)
                .padding(start = 20.dp)
                .size(22.dp)
                .graphicsLayer {
                    alpha = progress
                    rotationZ = progress * 180f
                }
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .offset { IntOffset(offset.value.roundToInt(), 0) }
                .background(colors.surfaceContainer, shape)
                .draggable(
                    orientation = Orientation.Horizontal,
                    state = rememberDraggableState { delta ->
                        scope.launch { offset.snapTo((offset.value + delta).coerceIn(0f, limitPx)) }
                    },
                    onDragStopped = {
                        if (offset.value >= thresholdPx) {
                            haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                            actions.onCycle(task)
                        }
                        offset.animateTo(0f, tween(260))
                    }
                )
                .combinedClickable(
                    onClick = { actions.onOpenPage(task.pageId) },
                    onLongClick = {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        actions.onChooseStatus(task)
                    }
                )
                .padding(start = 2.dp, end = 16.dp, top = 2.dp, bottom = 2.dp),
            verticalAlignment = Alignment.Top
        ) {
            DoneRing(
                state = task.state,
                showsState = showsState,
                onClick = { actions.onToggleDone(task) }
            )
            Column(
                modifier = Modifier
                    .weight(1f)
                    .padding(top = 10.dp, bottom = 8.dp),
                verticalArrangement = Arrangement.spacedBy(1.dp)
            ) {
                Text(
                    text = task.text,
                    fontFamily = InterFontFamily,
                    fontSize = 15.sp,
                    lineHeight = 21.sp,
                    color = if (isDone) colors.textTertiary else colors.textPrimary,
                    textDecoration = if (isDone) TextDecoration.LineThrough else TextDecoration.None
                )
                Text(
                    text = task.source,
                    fontFamily = InterFontFamily,
                    fontSize = 12.5.sp,
                    color = colors.textTertiary
                )
            }
        }
    }
}

@Composable
private fun DoneRing(state: TaskMarkState, showsState: Boolean, onClick: () -> Unit) {
    val colors = PithTheme.colors
    val isDone = state == TaskMarkState.DONE
    val markInstead = showsState && state != TaskMarkState.DONE && state != TaskMarkState.TODO
    val ring = if (isDone) colors.done else colors.textTertiary.copy(alpha = 0.45f)
    val tick = colors.surface
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .selectable(
                selected = isDone,
                interactionSource = null,
                indication = ripple(bounded = false, radius = 20.dp),
                role = Role.Checkbox,
                onClick = onClick
            )
            .semantics { contentDescription = if (isDone) "Done" else "Not done" },
        contentAlignment = Alignment.Center
    ) {
        if (markInstead) {
            TaskMark(state = state, size = 20.dp)
            return@Box
        }
        Box(
            modifier = Modifier
                .size(20.dp)
                .drawBehind {
                    val strokePx = 1.6.dp.toPx()
                    if (isDone) {
                        drawCircle(ring)
                        val w = size.width
                        val path = androidx.compose.ui.graphics.Path().apply {
                            moveTo(w * 0.3f, w * 0.52f)
                            lineTo(w * 0.45f, w * 0.66f)
                            lineTo(w * 0.72f, w * 0.38f)
                        }
                        drawPath(path, tick, style = Stroke(width = 2.dp.toPx(), cap = androidx.compose.ui.graphics.StrokeCap.Round))
                    } else {
                        drawCircle(ring, radius = (size.minDimension - strokePx) / 2f, style = Stroke(strokePx))
                    }
                }
        )
    }
}

@Composable
private fun StatusPill(
    counts: TaskCountsUi,
    selected: TaskStatusFilter,
    onSelect: (TaskStatusFilter) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val haptics = LocalHapticFeedback.current
    val bounds = remember { mutableStateMapOf<TaskStatusFilter, ClosedFloatingPointRange<Float>>() }
    val currentSelected by rememberUpdatedState(selected)
    val currentOnSelect by rememberUpdatedState(onSelect)
    val pickAt: (Float) -> Unit = { x ->
        val hit = bounds.entries.firstOrNull { x in it.value }?.key
        if (hit != null && hit != currentSelected) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            currentOnSelect(hit)
        }
    }
    Row(
        modifier = modifier
            .shadow(10.dp, RoundedCornerShape(24.dp), clip = false)
            .clip(RoundedCornerShape(24.dp))
            .background(colors.surfaceContainerHigh)
            .padding(4.dp)
            .pointerInput(Unit) {
                detectHorizontalDragGestures(
                    onDragStart = { pickAt(it.x) },
                    onHorizontalDrag = { change, _ ->
                        change.consume()
                        pickAt(change.position.x)
                    }
                )
            }
            .selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        TaskStatusFilter.entries.forEach { filter ->
            val isSelected = filter == selected
            val count = counts.of(filter)
            val background by animateColorAsState(
                if (isSelected) colors.accentContainer else Color.Transparent,
                label = "statusPillOption"
            )
            Row(
                modifier = Modifier
                    .onGloballyPositioned { coords ->
                        val left = coords.positionInParent().x
                        bounds[filter] = left..(left + coords.size.width)
                    }
                    .height(40.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(background)
                    .selectable(selected = isSelected, role = Role.RadioButton, onClick = { onSelect(filter) })
                    .semantics { contentDescription = "${filter.label}, $count" }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                val state = filter.state
                if (state == null) {
                    Text(
                        text = "All",
                        fontFamily = InterFontFamily,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (isSelected) colors.onAccentContainer else colors.textSecondary
                    )
                } else {
                    TaskMark(state = state, size = 17.dp)
                }
                Text(
                    text = count.toString(),
                    fontFamily = InterFontFamily,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (isSelected) colors.onAccentContainer else colors.textSecondary
                )
            }
        }
    }
}
