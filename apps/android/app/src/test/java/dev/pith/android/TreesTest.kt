package dev.pith.android

import dev.pith.android.data.TreeEntry
import dev.pith.android.data.TreeList
import dev.pith.android.data.Trees
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TreesTest {
    private val mine = TreeEntry("default", "My notes", "pith.db")
    private val pith = TreeEntry("a1", "pith", "tree-a1.db")
    private val work = TreeEntry("b2", "Work", "tree-b2.db")

    @Test
    fun theFirstTreeKeepsTheOriginalDatabaseAndUnscopedSyncKeys() {
        assertEquals(TreeList(listOf(TreeEntry("default", "My notes", "pith.db")), "default"), Trees.initial)
        assertEquals("sync_server_url", Trees.scopedKey("sync_server_url", "default"))
        assertEquals("sync_server_url@a1", Trees.scopedKey("sync_server_url", "a1"))
        assertEquals("tree-a1.db", Trees.fileName("a1"))
    }

    @Test
    fun namesStayUniqueIgnoringCaseAndSpaces() {
        assertEquals("pith", Trees.uniqueName(" pith ", listOf("My notes")))
        assertEquals("My notes 2", Trees.uniqueName("My notes", listOf("My notes")))
        assertEquals("my notes 3", Trees.uniqueName("my notes", listOf("My Notes", "My notes 2")))
        assertEquals("My notes", Trees.uniqueName("   ", listOf("pith")))
    }

    @Test
    fun nextCyclesThroughTreesAndWrapsAround() {
        assertEquals(work, Trees.next(TreeList(listOf(mine, pith, work), "a1")))
        assertEquals(mine, Trees.next(TreeList(listOf(mine, pith, work), "b2")))
    }

    @Test
    fun theBadgeShowsTheFirstLetterOrDigit() {
        assertEquals("P", Trees.initialOf("pith"))
        assertEquals("2", Trees.initialOf("  2026 plans"))
        assertEquals("É", Trees.initialOf("école"))
        assertEquals("#", Trees.initialOf("##"))
    }

    @Test
    fun addingATreeOpensItWithItsOwnFile() {
        val added = Trees.add(TreeList(listOf(mine), "default"), "My notes", "c3")
        assertEquals(TreeList(listOf(mine, TreeEntry("c3", "My notes 2", "tree-c3.db")), "c3"), added)
    }

    @Test
    fun renamingChecksOnlyTheOtherTrees() {
        val list = TreeList(listOf(mine, pith), "default")
        assertEquals(TreeList(listOf(mine, pith), "default"), Trees.rename(list, "default", "My notes"))
        assertEquals(TreeList(listOf(mine, pith.copy(name = "my notes 2")), "default"), Trees.rename(list, "a1", "my notes"))
    }

    @Test
    fun theOpenTreeAndUnknownTreesCannotBeRemoved() {
        val list = TreeList(listOf(mine, pith), "a1")
        assertNull(Trees.remove(list, "a1"))
        assertNull(Trees.remove(list, "zz"))
        assertEquals(TreeList(listOf(pith), "a1"), Trees.remove(list, "default"))
    }
}
