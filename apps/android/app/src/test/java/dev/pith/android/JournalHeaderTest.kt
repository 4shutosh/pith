package dev.pith.android

import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.DayQuery
import dev.pith.android.model.JournalDayText
import dev.pith.android.model.TaskItemUi
import dev.pith.android.model.TaskSectionUi
import dev.pith.android.model.TaskSections
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate

class JournalHeaderTest {
    private val monday = LocalDate.of(2026, 12, 21)

    @Test
    fun todayAndYesterdayShowTheShortDateUnderneath() {
        assertEquals("Today", JournalDayText.title(monday, monday))
        assertEquals("Mon, Dec 21", JournalDayText.subtitle(monday, monday))
        assertEquals("Yesterday", JournalDayText.title(LocalDate.of(2026, 12, 20), monday))
        assertEquals("Sun, Dec 20", JournalDayText.subtitle(LocalDate.of(2026, 12, 20), monday))
    }

    @Test
    fun thisPastWeekNamesTheWeekdayWithoutRepeatingIt() {
        assertEquals("Wednesday", JournalDayText.title(LocalDate.of(2026, 12, 16), monday))
        assertEquals("Dec 16", JournalDayText.subtitle(LocalDate.of(2026, 12, 16), monday))
        assertEquals("Tuesday", JournalDayText.title(LocalDate.of(2026, 12, 15), monday))
    }

    @Test
    fun olderDaysLeadWithTheDateAndAddTheYearOnlyWhenItDiffers() {
        assertEquals("Dec 14", JournalDayText.title(LocalDate.of(2026, 12, 14), monday))
        assertEquals("Monday", JournalDayText.subtitle(LocalDate.of(2026, 12, 14), monday))
        assertEquals("Dec 31", JournalDayText.title(LocalDate.of(2025, 12, 31), monday))
        assertEquals("Wednesday, 2025", JournalDayText.subtitle(LocalDate.of(2025, 12, 31), monday))
    }

    @Test
    fun dayQueryReadsRelativeWords() {
        assertEquals(monday, DayQuery.parse("Today", monday))
        assertEquals(LocalDate.of(2026, 12, 20), DayQuery.parse("yesterday", monday))
        assertEquals(LocalDate.of(2026, 12, 18), DayQuery.parse("friday", monday))
        assertEquals(LocalDate.of(2026, 12, 18), DayQuery.parse("last fri", monday))
        assertEquals(LocalDate.of(2026, 12, 14), DayQuery.parse("monday", monday))
    }

    @Test
    fun dayQueryReadsMonthAndDayEitherWayAndNeverLandsInTheFuture() {
        assertEquals(LocalDate.of(2026, 12, 12), DayQuery.parse("dec 12", monday))
        assertEquals(LocalDate.of(2026, 12, 12), DayQuery.parse("12 December", monday))
        assertEquals(LocalDate.of(2025, 12, 25), DayQuery.parse("dec 25", monday))
        assertEquals(LocalDate.of(2026, 3, 1), DayQuery.parse("Mar 1", monday))
    }

    @Test
    fun dayQueryIgnoresTextThatIsNotADate() {
        assertNull(DayQuery.parse("sync", monday))
        assertNull(DayQuery.parse("feb 30", monday))
        assertNull(DayQuery.parse("pith roadmap", monday))
    }

    @Test
    fun mergeKeepsShownOrderUpdatesStateDropsGoneTasksAndAppendsNewOnes() {
        fun task(id: String, state: TaskMarkState) = TaskItemUi(id, 1L, "p", "Dec 21", id, state, emptyList())
        val shown = listOf(
            TaskSectionUi(TaskMarkState.DOING, listOf(task("a", TaskMarkState.DOING), task("b", TaskMarkState.DOING)), 2),
            TaskSectionUi(TaskMarkState.TODO, listOf(task("c", TaskMarkState.TODO), task("e", TaskMarkState.TODO)), 2),
            TaskSectionUi(TaskMarkState.WAITING, emptyList(), 0),
            TaskSectionUi(TaskMarkState.DONE, emptyList(), 0)
        )
        val fresh = listOf(
            TaskSectionUi(TaskMarkState.DOING, listOf(task("b", TaskMarkState.DOING)), 1),
            TaskSectionUi(TaskMarkState.TODO, listOf(task("d", TaskMarkState.TODO), task("c", TaskMarkState.TODO)), 2),
            TaskSectionUi(TaskMarkState.WAITING, emptyList(), 0),
            TaskSectionUi(TaskMarkState.DONE, listOf(task("a", TaskMarkState.DONE)), 1)
        )

        val merged = TaskSections.merge(shown, fresh)

        assertEquals(listOf(TaskMarkState.DOING, TaskMarkState.TODO, TaskMarkState.WAITING, TaskMarkState.DONE), merged.map { it.state })
        assertEquals(listOf("a" to TaskMarkState.DONE, "b" to TaskMarkState.DOING), merged[0].items.map { it.blockId to it.state })
        assertEquals(listOf("c", "d"), merged[1].items.map { it.blockId })
        assertEquals(emptyList<String>(), merged[3].items.map { it.blockId })
        assertEquals(listOf(1, 2, 0, 1), merged.map { it.total })
    }
}
