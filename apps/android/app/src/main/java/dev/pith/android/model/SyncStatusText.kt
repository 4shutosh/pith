package dev.pith.android.model

data class SyncStatusText(
    val title: String,
    val detail: String,
    val isProblem: Boolean
)

object SyncStatusFormatter {
    private const val MINUTE_MS = 60_000L
    private const val HOUR_MS = 60 * MINUTE_MS
    private const val DAY_MS = 24 * HOUR_MS

    fun syncedAgo(elapsedMs: Long): String = when {
        elapsedMs < MINUTE_MS -> "Synced just now"
        elapsedMs < HOUR_MS -> "Synced ${elapsedMs / MINUTE_MS} min ago"
        elapsedMs < DAY_MS -> "Synced ${elapsedMs / HOUR_MS} h ago"
        else -> "Synced ${elapsedMs / DAY_MS} d ago"
    }

    fun status(
        state: SyncIndicatorState,
        isOnline: Boolean,
        lastSyncedAt: Long?,
        pendingCount: Long,
        now: Long
    ): SyncStatusText {
        val synced = lastSyncedAt?.let { syncedAgo((now - it).coerceAtLeast(0L)) }
        return when {
            state == SyncIndicatorState.SYNCING -> SyncStatusText("Syncing…", synced ?: "", isProblem = false)
            state == SyncIndicatorState.ERROR -> SyncStatusText("Can't reach server", "Your changes are safe on this phone.", isProblem = true)
            !isOnline -> SyncStatusText("Offline", "Your changes are safe on this phone.", isProblem = true)
            pendingCount > 0L -> SyncStatusText("$pendingCount to send", synced ?: "", isProblem = false)
            else -> SyncStatusText("Up to date", synced ?: "", isProblem = false)
        }
    }

    fun summary(isConfigured: Boolean, status: SyncStatusText): String = when {
        !isConfigured -> "Off"
        status.isProblem || status.detail.isEmpty() -> status.title
        status.title == "Up to date" -> status.detail
        else -> status.title
    }
}
