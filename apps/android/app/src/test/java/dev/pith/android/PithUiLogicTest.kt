package dev.pith.android

import dev.pith.android.icons.TaskMarkState
import dev.pith.android.model.BlockRowUi
import dev.pith.android.theme.AccentPalette
import dev.pith.android.theme.SurfaceStyle
import dev.pith.android.theme.pithColorsFor
import org.junit.Assert.assertEquals
import org.junit.Test

class PithUiLogicTest {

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
    fun openCountLeavesOutDoneAndCanceled() {
        val counts = dev.pith.android.model.TaskCountsUi(todo = 1, doing = 2, waiting = 3, done = 4, canceled = 5)
        assertEquals(6, counts.open)
        assertEquals(1, counts.of(TaskMarkState.TODO))
        assertEquals(2, counts.of(TaskMarkState.DOING))
        assertEquals(3, counts.of(TaskMarkState.WAITING))
        assertEquals(4, counts.of(TaskMarkState.DONE))
        assertEquals(5, counts.of(TaskMarkState.CANCELED))
    }
}
