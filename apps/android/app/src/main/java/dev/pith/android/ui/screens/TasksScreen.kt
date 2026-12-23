package dev.pith.android.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.semantics.contentDescription
import dev.pith.android.model.TaskCountsUi
import kotlinx.coroutines.delay
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.LineIcons
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TaskSectionUi
import dev.pith.android.model.TrackedTagUi
import dev.pith.android.model.taskStateLabel
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import dev.pith.android.ui.components.ListRow
import dev.pith.android.ui.components.ListRowMetrics
import dev.pith.android.ui.components.SectionLabel
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

private val SwipeThreshold = 88.dp
private val SwipeLimit = 160.dp
private const val MOVED_ALPHA = 0.55f

class TaskActions(
    val onSelectTag: (String?) -> Unit,
    val onSelectStatus: (TaskMarkState?) -> Unit,
    val onUndo: () -> Unit,
    val onToggleDone: (TaskItemUi) -> Unit,
    val onCycle: (TaskItemUi) -> Unit,
    val onChooseStatus: (TaskItemUi) -> Unit,
    val onOpenPage: (String) -> Unit,
    val onToggleDoneSection: () -> Unit
)

@Composable
fun TasksScreen(
    trackedTags: List<TrackedTagUi>,
    sections: List<TaskSectionUi>,
    selectedTag: String?,
    isDoneOpen: Boolean,
    statusFilter: TaskMarkState?,
    counts: TaskCountsUi,
    changeCount: Int,
    isDockVisible: Boolean,
    actions: TaskActions,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    Box(modifier = modifier.fillMaxSize()) {
    Column(modifier = Modifier.fillMaxSize()) {
        TagChips(trackedTags, selectedTag, actions.onSelectTag)
        val shown = sections.filter { it.items.isNotEmpty() && (statusFilter == null || it.state == statusFilter) }
        if (shown.isEmpty()) {
            SectionLabel(if (statusFilter == null) "Nothing open" else "Nothing ${taskStateLabel(statusFilter).lowercase()}")
            return@Column
        }
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = 180.dp)
        ) {
            shown.forEach { section ->
                val isDone = section.state == TaskMarkState.DONE
                val folded = isDone && !isDoneOpen && statusFilter != TaskMarkState.DONE
                item(key = "label-${section.state}") {
                    SectionLabel(
                        text = "${taskStateLabel(section.state)} · ${section.total}",
                        modifier = if (isDone) Modifier.clickable(onClickLabel = if (folded) "Show done" else "Hide done", onClick = actions.onToggleDoneSection) else Modifier,
                        trailing = if (isDone) {
                            {
                                Icon(
                                    imageVector = LineIcons.ChevronRight,
                                    contentDescription = null,
                                    tint = colors.textTertiary,
                                    modifier = Modifier
                                        .size(12.dp)
                                        .graphicsLayer { rotationZ = if (folded) 0f else 90f }
                                )
                            }
                        } else {
                            null
                        }
                    )
                }
                if (!folded) {
                    items(section.items, key = { "${section.state}-${it.blockId}" }) { task ->
                        TaskRow(
                            task = task,
                            isMoved = task.state != section.state,
                            actions = actions,
                            modifier = Modifier.animateItem()
                        )
                    }
                }
            }
        }
    }
        StatusPillRow(
            counts = counts,
            selected = statusFilter,
            changeCount = changeCount,
            isDockVisible = isDockVisible,
            onSelect = actions.onSelectStatus,
            onUndo = actions.onUndo,
            modifier = Modifier.align(Alignment.BottomCenter)
        )
    }
}

private val PillAboveDock = 86.dp
private val PillAtBottom = 14.dp
private const val UNDO_VISIBLE_MS = 8_000L
private val PillStates = listOf(TaskMarkState.TODO, TaskMarkState.DOING, TaskMarkState.WAITING, TaskMarkState.DONE)

@Composable
private fun StatusPillRow(
    counts: TaskCountsUi,
    selected: TaskMarkState?,
    changeCount: Int,
    isDockVisible: Boolean,
    onSelect: (TaskMarkState?) -> Unit,
    onUndo: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val bottom by animateDpAsState(
        if (isDockVisible) PillAboveDock else PillAtBottom,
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
        modifier = modifier
            .navigationBarsPadding()
            .padding(bottom = bottom),
        verticalAlignment = Alignment.CenterVertically
    ) {
        StatusPill(counts = counts, selected = selected, onSelect = onSelect)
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
                        onUndo()
                    },
                contentAlignment = Alignment.Center
            ) {
                Icon(LineIcons.Undo, contentDescription = "Undo", tint = colors.textPrimary, modifier = Modifier.size(22.dp))
            }
        }
    }
}

@Composable
private fun StatusPill(
    counts: TaskCountsUi,
    selected: TaskMarkState?,
    onSelect: (TaskMarkState?) -> Unit
) {
    val colors = PithTheme.colors
    val haptics = LocalHapticFeedback.current
    val bounds = remember { mutableStateMapOf<TaskMarkState, ClosedFloatingPointRange<Float>>() }
    val currentSelected by rememberUpdatedState(selected)
    val currentOnSelect by rememberUpdatedState(onSelect)
    val scrubTo: (Float) -> Unit = { x ->
        val hit = bounds.entries.firstOrNull { x in it.value }?.key
        if (hit != null && hit != currentSelected) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            currentOnSelect(hit)
        }
    }
    Row(
        modifier = Modifier
            .shadow(10.dp, RoundedCornerShape(24.dp), clip = false)
            .clip(RoundedCornerShape(24.dp))
            .background(colors.surfaceContainerHigh)
            .padding(4.dp)
            .pointerInput(Unit) {
                detectHorizontalDragGestures(
                    onDragStart = { scrubTo(it.x) },
                    onHorizontalDrag = { change, _ ->
                        change.consume()
                        scrubTo(change.position.x)
                    }
                )
            }
            .selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        PillStates.forEach { state ->
            val isSelected = state == selected
            val background by animateColorAsState(if (isSelected) colors.accentContainer else Color.Transparent, label = "statusOption")
            Row(
                modifier = Modifier
                    .onGloballyPositioned { coords ->
                        val left = coords.positionInParent().x
                        bounds[state] = left..(left + coords.size.width)
                    }
                    .height(40.dp)
                    .clip(RoundedCornerShape(20.dp))
                    .background(background)
                    .selectable(selected = isSelected, role = Role.Tab, onClick = { onSelect(state) })
                    .semantics { contentDescription = "${taskStateLabel(state)}, ${counts.of(state)}" }
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                TaskMark(state = state, size = 17.dp)
                Text(
                    text = counts.of(state).toString(),
                    fontFamily = InterFontFamily,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (isSelected) colors.onAccentContainer else colors.textSecondary
                )
            }
        }
        AnimatedVisibility(
            visible = selected != null,
            enter = fadeIn() + expandHorizontally(expandFrom = Alignment.Start),
            exit = fadeOut() + shrinkHorizontally(shrinkTowards = Alignment.Start)
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .clickable(onClickLabel = "Show all") { onSelect(null) },
                contentAlignment = Alignment.Center
            ) {
                Icon(LineIcons.Close, contentDescription = "Show all", tint = colors.textSecondary, modifier = Modifier.size(18.dp))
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
            .padding(horizontal = ListRowMetrics.Gutter, vertical = 4.dp),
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
    Box(
        modifier = Modifier
            .height(32.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(if (isSelected) colors.accentContainer else colors.surfaceContainer)
            .selectable(selected = isSelected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            fontFamily = InterFontFamily,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            color = if (isSelected) colors.onAccentContainer else colors.textSecondary
        )
    }
}

@Composable
private fun TaskRow(
    task: TaskItemUi,
    isMoved: Boolean,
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
    val progress = (offset.value / thresholdPx).coerceIn(0f, 1f)
    val isClosed = task.state == TaskMarkState.DONE || task.state == TaskMarkState.CANCELED

    Box(
        modifier = modifier
            .fillMaxWidth()
            .alpha(if (isMoved) MOVED_ALPHA else 1f)
            .semantics {
                customActions = listOf(
                    CustomAccessibilityAction(if (task.state == TaskMarkState.DONE) "Mark not done" else "Mark done") { actions.onToggleDone(task); true },
                    CustomAccessibilityAction("Move to next status") { actions.onCycle(task); true },
                    CustomAccessibilityAction("Change status") { actions.onChooseStatus(task); true }
                )
            }
    ) {
        Box(
            modifier = Modifier
                .matchParentSize()
                .padding(horizontal = ListRowMetrics.Gutter - ListRowMetrics.Bleed)
                .clip(RoundedCornerShape(ListRowMetrics.Radius))
                .background(if (offset.value > 0f) colors.accentContainer else colors.surface)
        ) {
            Icon(
                imageVector = LineIcons.Cycle,
                contentDescription = null,
                tint = colors.onAccentContainer,
                modifier = Modifier
                    .align(Alignment.CenterStart)
                    .padding(start = 16.dp)
                    .size(20.dp)
                    .graphicsLayer {
                        alpha = progress
                        rotationZ = progress * 180f
                    }
            )
        }
        ListRow(
            title = AnnotatedString(task.text),
            meta = task.source,
            struck = isClosed,
            modifier = Modifier
                .offset { IntOffset(offset.value.roundToInt(), 0) }
                .background(colors.surface)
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
                ),
            leading = {
                Box(
                    modifier = Modifier
                        .requiredSize(40.dp)
                        .clip(CircleShape)
                        .clickable(onClickLabel = if (task.state == TaskMarkState.DONE) "Mark not done" else "Mark done") { actions.onToggleDone(task) },
                    contentAlignment = Alignment.Center
                ) {
                    TaskMark(state = task.state, size = 16.dp)
                }
            },
            onLongClick = {
                haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                actions.onChooseStatus(task)
            },
            onClick = { actions.onOpenPage(task.pageId) }
        )
    }
}
