package dev.pith.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.pith.android.icons.TaskMark
import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.CalendarLayout
import dev.pith.android.model.LibraryTab
import dev.pith.android.model.PageSummaryUi
import dev.pith.android.model.TrackedTagUi
import dev.pith.android.theme.InterFontFamily
import dev.pith.android.theme.PithTheme
import java.time.LocalDate
import java.time.YearMonth

@Composable
fun LibraryScreen(
    subTab: LibraryTab,
    onSelectSubTab: (LibraryTab) -> Unit,
    writtenDays: Set<LocalDate>,
    selectedDate: LocalDate,
    selectedDayPreview: List<String>,
    pages: List<PageSummaryUi>,
    trackedTags: List<TrackedTagUi>,
    onSelectDate: (LocalDate) -> Unit,
    onOpenJournalDate: (LocalDate) -> Unit,
    onOpenPage: (String) -> Unit,
    onOpenTag: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = PithTheme.colors

    Column(modifier = modifier.fillMaxSize()) {
        GlidingTabRow(
            tabs = LibraryTab.entries.map { it.label },
            selectedIndex = LibraryTab.entries.indexOf(subTab),
            onSelectIndex = { onSelectSubTab(LibraryTab.entries[it]) },
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp)
        )

        when (subTab) {
            LibraryTab.JOURNALS -> {
                val today = remember { LocalDate.now() }
                val month = remember(selectedDate) { YearMonth.from(selectedDate) }
                val cells = remember(month, writtenDays, today) {
                    CalendarLayout.buildMonthCells(month, writtenDays, today)
                }

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 132.dp)
                ) {
                    item(key = "cal-month") {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 12.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                text = CalendarLayout.formatMonthHeader(month),
                                fontFamily = InterFontFamily,
                                fontSize = 14.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textStrong
                            )
                            if (selectedDate != today) {
                                Text(
                                    text = "Today",
                                    fontFamily = InterFontFamily,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.accent,
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .clickable { onSelectDate(today) }
                                        .padding(horizontal = 10.dp, vertical = 4.dp)
                                )
                            }
                        }
                    }

                    item(key = "cal-dows") {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 6.dp)
                        ) {
                            listOf("M", "T", "W", "T", "F", "S", "S").forEach { dow ->
                                Text(
                                    text = dow,
                                    fontFamily = InterFontFamily,
                                    fontSize = 11.sp,
                                    color = colors.textTertiary,
                                    textAlign = TextAlign.Center,
                                    modifier = Modifier.weight(1f)
                                )
                            }
                        }
                    }

                    val rows = cells.chunked(7)
                    items(rows.size, key = { "cal-row-$it" }) { rowIdx ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 2.dp)
                        ) {
                            val rowCells = rows[rowIdx]
                            for (col in 0 until 7) {
                                val cell = rowCells.getOrNull(col)
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .height(38.dp),
                                    contentAlignment = Alignment.Center
                                ) {
                                    if (cell?.date != null && cell.dayOfMonth != null) {
                                        val isSelected = cell.date == selectedDate
                                        Box(
                                            modifier = Modifier
                                                .size(36.dp)
                                                .clip(CircleShape)
                                                .background(if (isSelected) colors.accentContainer else Color.Transparent)
                                                .alpha(if (cell.isFuture) 0.36f else 1f)
                                                .clickable { onSelectDate(cell.date) },
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Text(
                                                text = cell.dayOfMonth.toString(),
                                                fontFamily = InterFontFamily,
                                                fontSize = 13.sp,
                                                fontWeight = if (cell.isWritten || isSelected) FontWeight.SemiBold else FontWeight.Normal,
                                                color = when {
                                                    isSelected -> colors.onAccentContainer
                                                    cell.isWritten -> colors.textStrong
                                                    else -> colors.textTertiary
                                                }
                                            )
                                            if (cell.isToday) {
                                                Box(
                                                    modifier = Modifier
                                                        .align(Alignment.BottomCenter)
                                                        .padding(bottom = 4.dp)
                                                        .size(4.dp)
                                                        .clip(CircleShape)
                                                        .background(colors.accent)
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    item(key = "cal-preview") {
                        Spacer(modifier = Modifier.height(16.dp))
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(colors.surfaceContainer)
                                .clickable { onOpenJournalDate(selectedDate) }
                                .padding(horizontal = 16.dp, vertical = 14.dp)
                        ) {
                            Text(
                                text = CalendarLayout.formatDaySubtitle(selectedDate),
                                fontFamily = InterFontFamily,
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textStrong,
                                modifier = Modifier.padding(bottom = 6.dp)
                            )
                            if (selectedDayPreview.isEmpty()) {
                                Text(
                                    text = "No notes yet. Tap to open.",
                                    fontFamily = InterFontFamily,
                                    fontSize = 13.5.sp,
                                    color = colors.textTertiary
                                )
                            } else {
                                selectedDayPreview.take(3).forEach { line ->
                                    Text(
                                        text = "• $line",
                                        fontFamily = InterFontFamily,
                                        fontSize = 14.sp,
                                        lineHeight = 21.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                        color = colors.textSecondary
                                    )
                                }
                            }
                        }
                    }
                }
            }

            LibraryTab.PAGES -> {
                val nonJournals = remember(pages) { pages.filter { !it.isJournal } }
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 132.dp)
                ) {
                    if (nonJournals.isEmpty()) {
                        item {
                            Text(
                                text = "No pages yet",
                                fontFamily = InterFontFamily,
                                fontSize = 14.sp,
                                color = colors.textTertiary,
                                modifier = Modifier.padding(top = 40.dp)
                            )
                        }
                    } else {
                        items(nonJournals, key = { it.id }) { page ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(52.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .clickable { onOpenPage(page.id) }
                                    .padding(horizontal = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    text = page.title,
                                    fontFamily = InterFontFamily,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = colors.textStrong,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f)
                                )
                                Spacer(modifier = Modifier.width(12.dp))
                                Text(
                                    text = page.blockCount.toString(),
                                    fontFamily = InterFontFamily,
                                    fontSize = 12.5.sp,
                                    color = colors.textTertiary
                                )
                            }
                        }
                    }
                }
            }

            LibraryTab.TAGS -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 132.dp)
                ) {
                    if (trackedTags.isEmpty()) {
                        item {
                            Text(
                                text = "No tracked tags yet",
                                fontFamily = InterFontFamily,
                                fontSize = 14.sp,
                                color = colors.textTertiary,
                                modifier = Modifier.padding(top = 40.dp)
                            )
                        }
                    } else {
                        items(trackedTags, key = { it.pageId }) { tag ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(52.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .clickable { onOpenTag(tag.name) }
                                    .padding(horizontal = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    TaskMark(
                                        state = if (tag.openCount > 0) TaskMarkState.DOING else TaskMarkState.DONE,
                                        progress = tag.progress,
                                        size = 16.dp
                                    )
                                    Spacer(modifier = Modifier.width(12.dp))
                                    Text(
                                        text = "#${tag.name}",
                                        fontFamily = InterFontFamily,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Medium,
                                        color = colors.textStrong
                                    )
                                }
                                Text(
                                    text = "${tag.openCount} open",
                                    fontFamily = InterFontFamily,
                                    fontSize = 12.5.sp,
                                    color = if (tag.doingCount > 0) colors.accent else colors.textTertiary
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
