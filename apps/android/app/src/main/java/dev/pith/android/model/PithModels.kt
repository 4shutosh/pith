package dev.pith.android.model

import androidx.compose.runtime.Immutable
import dev.pith.android.icons.TaskMarkState
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale

enum class MainTab(val label: String) {
    JOURNAL("Journal"),
    TASKS("Tasks"),
    LIBRARY("Library")
}

enum class LibraryTab(val label: String) {
    JOURNALS("Journals"),
    PAGES("Pages"),
    TAGS("Tags")
}

enum class TaskStatusFilter(val label: String) {
    OPEN("Open"),
    DOING("Doing"),
    WAITING("Waiting"),
    DONE("Done")
}

enum class SyncIndicatorState {
    IDLE,
    SYNCING,
    OFFLINE,
    ERROR
}

@Immutable
data class DisplayRunUi(
    val shown: String,
    val source: String,
    val style: RunStyleUi
)

enum class RunStyleUi {
    PLAIN,
    BOLD,
    ITALIC,
    STRIKE,
    HIGHLIGHT,
    CODE,
    PAGE_LINK,
    TAG,
    BLOCK_REF,
    LINK,
    HIDDEN
}

@Immutable
data class BlockRowUi(
    val id: String,
    val pageId: String,
    val depth: Int,
    val content: String,
    val version: Long,
    val collapsed: Boolean,
    val hasChildren: Boolean,
    val taskState: TaskMarkState?,
    val subtaskDone: Int,
    val subtaskTotal: Int,
    val runs: List<DisplayRunUi>,
    val isHeading: Boolean
) {
    val taskProgress: Float
        get() = when {
            subtaskTotal > 0 -> subtaskDone.toFloat() / subtaskTotal.toFloat()
            taskState == TaskMarkState.DOING -> 0.5f
            taskState == TaskMarkState.DONE -> 1f
            else -> 0f
        }
}

@Immutable
data class JournalSectionUi(
    val pageId: String?,
    val dateIso: String,
    val title: String,
    val subtitle: String,
    val isToday: Boolean,
    val blocks: List<BlockRowUi>
)

data class PagePropertyUi(
    val key: String,
    val value: String
)

data class LinkedRefUi(
    val sourcePageId: String,
    val sourcePageTitle: String,
    val blockId: String,
    val snippet: String
)

@Immutable
data class OpenPageUi(
    val id: String,
    val title: String,
    val subtitle: String,
    val isJournal: Boolean,
    val favorite: Boolean,
    val documentMode: Boolean,
    val properties: List<PagePropertyUi>,
    val blocks: List<BlockRowUi>,
    val documentText: String?,
    val linkedRefs: List<LinkedRefUi>,
    val zoomBlockId: String? = null,
    val zoomTitle: String? = null
)

@Immutable
data class PageSummaryUi(
    val id: String,
    val title: String,
    val isJournal: Boolean,
    val journalDay: Int?,
    val favorite: Boolean,
    val blockCount: Int,
    val updatedAt: Long
)

@Immutable
data class TrackedTagUi(
    val pageId: String,
    val name: String,
    val isDefault: Boolean,
    val openCount: Int,
    val doneCount: Int,
    val doingCount: Int
) {
    val progress: Float
        get() {
            val total = openCount + doneCount
            return if (total > 0) doneCount.toFloat() / total.toFloat() else 0f
        }
}

@Immutable
data class TaskItemUi(
    val blockId: String,
    val pageId: String,
    val pageTitle: String,
    val text: String,
    val state: TaskMarkState,
    val tags: List<String>,
    val subtaskDone: Int,
    val subtaskTotal: Int
)

enum class SearchHitKind {
    PAGE,
    JOURNAL,
    BLOCK
}

data class SearchSegmentUi(
    val text: String,
    val highlighted: Boolean
)

@Immutable
data class SearchHitUi(
    val id: String,
    val pageId: String,
    val blockId: String?,
    val kind: SearchHitKind,
    val segments: List<SearchSegmentUi>,
    val subtitle: String
)

data class CompletionSuggestionUi(
    val value: String,
    val label: String,
    val isTag: Boolean
)

data class CalendarCellUi(
    val date: LocalDate?,
    val dayOfMonth: Int?,
    val isWritten: Boolean,
    val isToday: Boolean,
    val isFuture: Boolean
)

@Immutable
data class GraphPatchUi(
    val reloadAll: Boolean,
    val pagesChanged: Boolean,
    val restructuredPageIds: Set<String>,
    val updatedBlocks: Map<String, BlockRowUi>,
    val tasksChanged: Boolean
)

object CalendarLayout {
    fun buildMonthCells(
        month: YearMonth,
        writtenDays: Set<LocalDate>,
        today: LocalDate
    ): List<CalendarCellUi> {
        val firstDay = month.atDay(1)
        val leadingBlanks = firstDay.dayOfWeek.value - 1
        val cells = mutableListOf<CalendarCellUi>()
        repeat(leadingBlanks) {
            cells += CalendarCellUi(
                date = null,
                dayOfMonth = null,
                isWritten = false,
                isToday = false,
                isFuture = false
            )
        }
        for (day in 1..month.lengthOfMonth()) {
            val date = month.atDay(day)
            cells += CalendarCellUi(
                date = date,
                dayOfMonth = day,
                isWritten = date in writtenDays,
                isToday = date == today,
                isFuture = date.isAfter(today)
            )
        }
        return cells
    }

    fun formatDaySubtitle(date: LocalDate): String {
        val formatter = DateTimeFormatter.ofPattern("EEEE, MMM d", Locale.US)
        return date.format(formatter)
    }

    fun formatMonthHeader(month: YearMonth): String {
        val formatter = DateTimeFormatter.ofPattern("MMMM yyyy", Locale.US)
        return month.atDay(1).format(formatter)
    }
}

object TaskFilterEngine {
    fun filterTasks(
        items: List<TaskItemUi>,
        selectedTag: String?,
        statusFilter: TaskStatusFilter
    ): List<TaskItemUi> {
        return items.filter { item ->
            val tagMatch = selectedTag == null || item.tags.any { it.equals(selectedTag, ignoreCase = true) }
            val statusMatch = when (statusFilter) {
                TaskStatusFilter.OPEN -> item.state == TaskMarkState.TODO ||
                    item.state == TaskMarkState.DOING ||
                    item.state == TaskMarkState.WAITING
                TaskStatusFilter.DOING -> item.state == TaskMarkState.DOING
                TaskStatusFilter.WAITING -> item.state == TaskMarkState.WAITING
                TaskStatusFilter.DONE -> item.state == TaskMarkState.DONE
            }
            tagMatch && statusMatch
        }
    }

    fun groupByPage(items: List<TaskItemUi>): List<Pair<String, List<TaskItemUi>>> {
        val ordered = LinkedHashMap<String, MutableList<TaskItemUi>>()
        for (item in items) {
            ordered.getOrPut(item.pageId) { mutableListOf() }.add(item)
        }
        return ordered.entries.map { it.key to it.value }
    }
}
