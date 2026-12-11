package dev.pith.android.ui.screens

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.TaskFilterEngine
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TaskStatusFilter
import dev.pith.android.model.TrackedTagUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithLineHeightStyle
import dev.pith.android.theme.PithPlatformTextStyle
import dev.pith.android.theme.PithTheme
import kotlin.math.roundToInt

@Composable
fun TasksScreen(
    trackedTags: List<TrackedTagUi>,
    tasks: List<TaskItemUi>,
    selectedTag: String?,
    statusFilter: TaskStatusFilter,
    onSelectTag: (String?) -> Unit,
    onSelectStatus: (TaskStatusFilter) -> Unit,
    onTaskMarkClick: (TaskItemUi) -> Unit,
    onOpenPage: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val filtered = remember(tasks, selectedTag, statusFilter) {
        TaskFilterEngine.filterTasks(tasks, selectedTag, statusFilter)
    }
    val groups = remember(filtered) {
        TaskFilterEngine.groupByPage(filtered)
    }

    Column(modifier = modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            TonalFilterChip(
                label = "All",
                selected = selectedTag == null,
                onClick = { onSelectTag(null) }
            )
            trackedTags.forEach { tag ->
                TonalFilterChip(
                    label = "#${tag.name}",
                    selected = selectedTag.equals(tag.name, ignoreCase = true),
                    onClick = { onSelectTag(tag.name) }
                )
            }
        }

        GlidingTabRow(
            tabs = TaskStatusFilter.entries.map { it.label },
            selectedIndex = TaskStatusFilter.entries.indexOf(statusFilter),
            onSelectIndex = { onSelectStatus(TaskStatusFilter.entries[it]) },
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 6.dp)
        )

        if (groups.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 56.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = "All clear",
                    fontFamily = InterFontFamily,
                    fontSize = 14.5.sp,
                    color = colors.textTertiary
                )
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 136.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                groups.forEach { (pageId, pageTasks) ->
                    val pageTitle = pageTasks.first().pageTitle
                    item(key = "group-$pageId") {
                        Text(
                            text = pageTitle,
                            fontFamily = InterFontFamily,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textTertiary,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onOpenPage(pageId) }
                                .padding(start = 4.dp, top = 12.dp, bottom = 6.dp)
                        )
                    }
                    items(pageTasks, key = { it.blockId }) { task ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .clickable { onOpenPage(task.pageId) }
                                .padding(horizontal = 4.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.Top
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(20.dp)
                                    .height(22.dp)
                                    .clip(CircleShape)
                                    .clickable { onTaskMarkClick(task) },
                                contentAlignment = Alignment.Center
                            ) {
                                val prog = if (task.subtaskTotal > 0) {
                                    task.subtaskDone.toFloat() / task.subtaskTotal.toFloat()
                                } else 0.5f
                                TaskMark(state = task.state, progress = prog, size = 16.dp)
                            }
                            Spacer(modifier = Modifier.width(8.dp))
                            Text(
                                text = task.text,
                                style = androidx.compose.ui.text.TextStyle(
                                    fontFamily = InterFontFamily,
                                    fontSize = 15.sp,
                                    lineHeight = 22.sp,
                                    color = if (task.state == TaskMarkState.DONE) colors.textTertiary else colors.textPrimary,
                                    textDecoration = if (task.state == TaskMarkState.DONE) TextDecoration.LineThrough else TextDecoration.None,
                                    platformStyle = PithPlatformTextStyle,
                                    lineHeightStyle = PithLineHeightStyle
                                ),
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun TonalFilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit
) {
    val colors = PithTheme.colors
    Box(
        modifier = Modifier
            .height(32.dp)
            .clip(CircleShape)
            .background(if (selected) colors.accentContainer else colors.surfaceContainer)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            fontFamily = InterFontFamily,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            color = if (selected) colors.onAccentContainer else colors.textSecondary
        )
    }
}

@Composable
fun GlidingTabRow(
    tabs: List<String>,
    selectedIndex: Int,
    onSelectIndex: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors
    val density = LocalDensity.current
    val bounds = remember { mutableStateMapOf<Int, Pair<Float, Float>>() }
    val active = bounds[selectedIndex]

    val indicatorX by animateFloatAsState(
        targetValue = active?.first ?: 0f,
        animationSpec = spring(dampingRatio = 0.78f, stiffness = 420f),
        label = "tabIndX"
    )
    val indicatorW by animateDpAsState(
        targetValue = with(density) { (active?.second ?: 0f).toDp() },
        animationSpec = spring(dampingRatio = 0.78f, stiffness = 420f),
        label = "tabIndW"
    )

    Column(modifier = modifier.fillMaxWidth()) {
        Box(modifier = Modifier.fillMaxWidth()) {
            Row(horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                tabs.forEachIndexed { idx, title ->
                    val isSelected = idx == selectedIndex
                    Text(
                        text = title,
                        fontFamily = InterFontFamily,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = if (isSelected) colors.textStrong else colors.textTertiary,
                        modifier = Modifier
                            .onGloballyPositioned { coords ->
                                bounds[idx] = coords.positionInParent().x to coords.size.width.toFloat()
                            }
                            .clickable { onSelectIndex(idx) }
                            .padding(top = 6.dp, bottom = 11.dp)
                    )
                }
            }

            if (active != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .offset { IntOffset(indicatorX.roundToInt(), 0) }
                        .width(indicatorW)
                        .height(2.5.dp)
                        .clip(RoundedCornerShape(topStart = 3.dp, topEnd = 3.dp))
                        .background(colors.accent)
                )
            }
        }
        HorizontalDivider(color = colors.outlineVariant, thickness = 1.dp)
    }
}
