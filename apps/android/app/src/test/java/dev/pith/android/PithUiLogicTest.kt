package dev.pith.android

import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.BlockRowUi
import dev.pith.android.model.CalendarLayout
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.SurfaceStyle
import dev.pith.android.theme.pithColorsFor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.YearMonth

class PithUiLogicTest {

    @Test
    fun calendarMonthGridStartsMondayWithLeadingBlanks() {
        val dec2026 = YearMonth.of(2026, 12)
        val today = LocalDate.of(2026, 12, 11)
        val written = setOf(LocalDate.of(2026, 12, 10), LocalDate.of(2026, 12, 11))

        val cells = CalendarLayout.buildMonthCells(dec2026, written, today)

        assertEquals(32, cells.size)
        assertNull(cells[0].date)
        assertEquals(1, cells[1].dayOfMonth)
        assertFalse(cells[1].isWritten)
        assertEquals(10, cells[10].dayOfMonth)
        assertTrue(cells[10].isWritten)
        assertFalse(cells[10].isToday)
        assertEquals(11, cells[11].dayOfMonth)
        assertTrue(cells[11].isToday)
        assertTrue(cells[11].isWritten)
        assertFalse(cells[11].isFuture)
        assertEquals(12, cells[12].dayOfMonth)
        assertTrue(cells[12].isFuture)
    }

    @Test
    fun blockRowProgressUsesSubtaskRatioWhenPresent() {
        val withSubtasks = BlockRowUi(
            id = "b1",
            pageId = "p1",
            depth = 0,
            content = "Parent",
            version = 1,
            collapsed = false,
            hasChildren = true,
            taskState = TaskMarkState.DOING,
            subtaskDone = 3,
            subtaskTotal = 4,
            runs = emptyList(),
            isHeading = false
        )
        assertEquals(0.75f, withSubtasks.taskProgress, 0.001f)

        val leafDoing = withSubtasks.copy(subtaskDone = 0, subtaskTotal = 0)
        assertEquals(0.5f, leafDoing.taskProgress, 0.001f)
    }

    @Test
    fun pithThemeTokensMatchWarmAndPurePalettes() {
        val warmDark = pithColorsFor(dark = true, surfaceStyle = SurfaceStyle.WARM, accent = AccentPalette.AMBER)
        assertEquals(0xFF171614.toInt(), warmDark.surface.value.shr(32).toInt())
        assertEquals(0xFF262420.toInt(), warmDark.dockBackground.value.shr(32).toInt())
        assertEquals(0xFFE4A762.toInt(), warmDark.accent.value.shr(32).toInt())

        val warmLight = pithColorsFor(dark = false, surfaceStyle = SurfaceStyle.WARM, accent = AccentPalette.AMBER)
        assertEquals(0xFFFCFBF8.toInt(), warmLight.surface.value.shr(32).toInt())
        assertEquals(0xFFFFFFFF.toInt(), warmLight.dockBackground.value.shr(32).toInt())

        val pureLight = pithColorsFor(dark = false, surfaceStyle = SurfaceStyle.PURE, accent = AccentPalette.SAGE)
        assertEquals(0xFFFFFFFF.toInt(), pureLight.surface.value.shr(32).toInt())
        assertEquals(0xFF1D7554.toInt(), pureLight.accent.value.shr(32).toInt())
    }

    @Test
    fun allCountsEveryTaskIncludingCanceled() {
        val counts = dev.pith.android.model.TaskCountsUi(todo = 1, doing = 2, waiting = 3, done = 4, canceled = 5)
        assertEquals(15, counts.of(dev.pith.android.model.TaskStatusFilter.ALL))
        assertEquals(6, counts.open)
        assertEquals(4, counts.of(dev.pith.android.model.TaskStatusFilter.DONE))
    }
}
