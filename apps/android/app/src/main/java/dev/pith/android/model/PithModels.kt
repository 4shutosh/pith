package dev.pith.android.model

import androidx.compose.runtime.Immutable
import dev.pith.android.icons.TaskMarkState
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

enum class MainTab(val label: String) {
    JOURNAL("Journal"),
    TASKS("Tasks"),
    FIND("Find")
}

fun taskStateLabel(state: TaskMarkState?): String = when (state) {
    TaskMarkState.TODO -> "To do"
    TaskMarkState.DOING -> "In progress"
    TaskMarkState.WAITING -> "Waiting"
    TaskMarkState.DONE -> "Done"
    TaskMarkState.CANCELED -> "Canceled"
    null -> "a note"
}

@Immutable
data class TreeUi(
    val id: String,
    val name: String,
    val initial: String,
    val isActive: Boolean,
    val isSynced: Boolean
)

@Immutable
data class TaskCountsUi(
    val todo: Int = 0,
    val doing: Int = 0,
    val waiting: Int = 0,
    val done: Int = 0,
    val canceled: Int = 0
) {
    val open: Int get() = todo + doing + waiting

    fun of(state: TaskMarkState): Int = when (state) {
        TaskMarkState.TODO -> todo
        TaskMarkState.DOING -> doing
        TaskMarkState.WAITING -> waiting
        TaskMarkState.DONE -> done
        TaskMarkState.CANCELED -> canceled
    }
}

enum class SyncIndicatorState {
    IDLE,
    SYNCING,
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
    val date: LocalDate?,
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
    val counts: TaskCountsUi
) {
    val openCount: Int get() = counts.open
    val doneCount: Int get() = counts.done
    val doingCount: Int get() = counts.doing

    val progress: Float
        get() {
            val total = openCount + doneCount
            return if (total > 0) doneCount.toFloat() / total.toFloat() else 0f
        }
}

@Immutable
data class TaskItemUi(
    val blockId: String,
    val version: Long,
    val pageId: String,
    val source: String,
    val text: String,
    val state: TaskMarkState,
    val tags: List<String>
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

@Immutable
data class GraphPatchUi(
    val reloadAll: Boolean,
    val pagesChanged: Boolean,
    val restructuredPageIds: Set<String>,
    val updatedBlocks: Map<String, BlockRowUi>,
    val tasksChanged: Boolean
)

object CalendarLayout {
    fun formatDaySubtitle(date: LocalDate): String {
        val formatter = DateTimeFormatter.ofPattern("EEEE, MMM d", Locale.US)
        return date.format(formatter)
    }
}

object JournalDayText {
    private const val RECENT_DAYS = 7L
    private val weekday = DateTimeFormatter.ofPattern("EEEE", Locale.US)
    private val shortWeekdayDate = DateTimeFormatter.ofPattern("EEE, MMM d", Locale.US)
    private val monthDay = DateTimeFormatter.ofPattern("MMM d", Locale.US)

    fun title(date: LocalDate, today: LocalDate): String = when {
        date == today -> "Today"
        date == today.minusDays(1) -> "Yesterday"
        isRecent(date, today) -> date.format(weekday)
        else -> date.format(monthDay)
    }

    fun subtitle(date: LocalDate, today: LocalDate): String {
        val base = when {
            date == today || date == today.minusDays(1) -> date.format(shortWeekdayDate)
            isRecent(date, today) -> date.format(monthDay)
            else -> date.format(weekday)
        }
        return if (date.year != today.year) "$base, ${date.year}" else base
    }

    private fun isRecent(date: LocalDate, today: LocalDate): Boolean =
        date.isAfter(today.minusDays(RECENT_DAYS)) && !date.isAfter(today)
}

object DayQuery {
    private val months = listOf("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
    private val weekdays = listOf("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
    private val monthThenDay = Regex("^([a-z]{3,9})\\.?\\s+(\\d{1,2})$")
    private val dayThenMonth = Regex("^(\\d{1,2})\\s+([a-z]{3,9})\\.?$")
    private val weekdayName = Regex("^(last\\s+)?([a-z]{3,9})$")

    fun parse(query: String, today: LocalDate): LocalDate? {
        val q = query.trim().lowercase(Locale.US)
        if (q == "today") return today
        if (q == "yesterday") return today.minusDays(1)
        weekdayName.matchEntire(q)?.let { match -> lastWeekday(match.groupValues[2], today)?.let { return it } }
        val (monthWord, dayText) = monthThenDay.matchEntire(q)?.let { it.groupValues[1] to it.groupValues[2] }
            ?: dayThenMonth.matchEntire(q)?.let { it.groupValues[2] to it.groupValues[1] }
            ?: return null
        val month = months.indexOfFirst { monthWord.startsWith(it) } + 1
        if (month == 0) return null
        val day = dayText.toInt()
        val thisYear = runCatching { LocalDate.of(today.year, month, day) }.getOrNull() ?: return null
        return if (thisYear.isAfter(today)) runCatching { LocalDate.of(today.year - 1, month, day) }.getOrNull() else thisYear
    }

    private fun lastWeekday(word: String, today: LocalDate): LocalDate? {
        val index = weekdays.indexOfFirst { it.startsWith(word) }
        if (index < 0) return null
        val back = (today.dayOfWeek.value - 1 - index + 7) % 7
        return today.minusDays(if (back == 0) 7L else back.toLong())
    }
}

@Immutable
data class TaskSectionUi(
    val state: TaskMarkState,
    val items: List<TaskItemUi>,
    val total: Int
)

object TaskSections {
    val order = listOf(TaskMarkState.DOING, TaskMarkState.TODO, TaskMarkState.WAITING, TaskMarkState.DONE)

    fun merge(shown: List<TaskSectionUi>, fresh: List<TaskSectionUi>): List<TaskSectionUi> {
        val freshById = fresh.flatMap { it.items }.associateBy { it.blockId }
        val shownIds = shown.flatMap { it.items }.mapTo(HashSet()) { it.blockId }
        return order.map { state ->
            val before = shown.firstOrNull { it.state == state }
            val after = fresh.firstOrNull { it.state == state }
            val kept = before?.items.orEmpty().mapNotNull { freshById[it.blockId] }
            val added = after?.items.orEmpty().filter { it.blockId !in shownIds }
            TaskSectionUi(state = state, items = kept + added, total = after?.total ?: before?.total ?: 0)
        }
    }
}
