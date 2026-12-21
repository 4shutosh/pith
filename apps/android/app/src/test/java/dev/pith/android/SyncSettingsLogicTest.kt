package dev.pith.android

import dev.pith.android.model.SettingsRoute
import dev.pith.android.model.SyncIndicatorState
import dev.pith.android.model.SyncStatusFormatter
import dev.pith.android.model.SyncStatusText
import dev.pith.android.ui.screens.settings.KeyFieldGrouping
import dev.pith.android.viewmodel.setupErrorText
import uniffi.pith_ffi.FfiException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SyncSettingsLogicTest {

    @Test
    fun keyFieldGroupsInFours() {
        assertEquals("AAAA BBBB CC", KeyFieldGrouping.grouped("AAAABBBBCC"))
        assertEquals("", KeyFieldGrouping.grouped(""))
    }

    @Test
    fun groupedOffsetsSkipTheSpacesBetweenGroups() {
        assertEquals(listOf(0, 4, 6, 9, 11), listOf(0, 4, 5, 8, 9).map(KeyFieldGrouping::groupedOffset))
        assertEquals(listOf(0, 4, 4, 5, 8, 9), listOf(0, 4, 5, 6, 10, 11).map(KeyFieldGrouping::cleanOffset))
    }

    @Test
    fun syncedAgoUsesTheLargestWholeUnit() {
        assertEquals("Synced just now", SyncStatusFormatter.syncedAgo(30_000L))
        assertEquals("Synced 5 min ago", SyncStatusFormatter.syncedAgo(5 * 60_000L))
        assertEquals("Synced 2 h ago", SyncStatusFormatter.syncedAgo(2 * 3_600_000L + 59_000L))
        assertEquals("Synced 3 d ago", SyncStatusFormatter.syncedAgo(3 * 86_400_000L))
    }

    @Test
    fun statusPrefersProblemsOverPendingAndHistory() {
        val now = 10_000_000L
        assertEquals(
            SyncStatusText("Can't reach server", "Your changes are safe on this phone.", isProblem = true),
            SyncStatusFormatter.status(SyncIndicatorState.ERROR, isOnline = true, lastSyncedAt = now - 120_000L, pendingCount = 3L, now = now)
        )
        assertEquals(
            SyncStatusText("Offline", "Your changes are safe on this phone.", isProblem = true),
            SyncStatusFormatter.status(SyncIndicatorState.IDLE, isOnline = false, lastSyncedAt = null, pendingCount = 0L, now = now)
        )
        assertEquals(
            SyncStatusText("3 to send", "Synced 2 min ago", isProblem = false),
            SyncStatusFormatter.status(SyncIndicatorState.IDLE, isOnline = true, lastSyncedAt = now - 120_000L, pendingCount = 3L, now = now)
        )
        assertEquals(
            SyncStatusText("Up to date", "", isProblem = false),
            SyncStatusFormatter.status(SyncIndicatorState.IDLE, isOnline = true, lastSyncedAt = null, pendingCount = 0L, now = now)
        )
    }

    @Test
    fun summaryIsShortLineForTheSettingsRow() {
        assertEquals("Off", SyncStatusFormatter.summary(false, SyncStatusText("Up to date", "", false)))
        assertEquals("Synced 2 min ago", SyncStatusFormatter.summary(true, SyncStatusText("Up to date", "Synced 2 min ago", false)))
        assertEquals("Up to date", SyncStatusFormatter.summary(true, SyncStatusText("Up to date", "", false)))
        assertEquals("Offline", SyncStatusFormatter.summary(true, SyncStatusText("Offline", "Your changes are safe on this phone.", true)))
        assertEquals("3 to send", SyncStatusFormatter.summary(true, SyncStatusText("3 to send", "Synced 2 min ago", false)))
    }

    @Test
    fun settingsBackStackWalksUpToMain() {
        assertEquals(SettingsRoute.SYNC_SETUP_SERVER, SettingsRoute.SYNC_SETUP_KEY.parent)
        assertEquals(SettingsRoute.SYNC, SettingsRoute.SYNC_SETUP_SERVER.parent)
        assertEquals(SettingsRoute.SYNC, SettingsRoute.SYNC_MANUAL.parent)
        assertEquals(SettingsRoute.SYNC, SettingsRoute.SYNC_JOIN.parent)
        assertEquals(SettingsRoute.MAIN, SettingsRoute.SYNC.parent)
        assertNull(SettingsRoute.MAIN.parent)
    }

    @Test
    fun aTreeThatSyncedBeforeIsToldToBeAddedAgain() {
        assertEquals(
            "This tree was synced before. Add it again from Trees to sync it.",
            setupErrorText(FfiException.Core("sync_already_enabled", "sync is already enabled on this graph"))
        )
        assertEquals(
            "Couldn't connect. Check the address and password.",
            setupErrorText(FfiException.Core("sync_http", "timeout"))
        )
        assertEquals("Couldn't connect. Check the address and password.", setupErrorText(null))
    }
}
