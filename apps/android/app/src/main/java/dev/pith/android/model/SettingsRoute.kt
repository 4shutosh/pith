package dev.pith.android.model

enum class SettingsRoute(val title: String, val parent: SettingsRoute?) {
    MAIN("Settings", null),
    SYNC("Sync", MAIN),
    SYNC_JOIN("Graph found", SYNC),
    SYNC_SETUP_SERVER("Your server", SYNC),
    SYNC_SETUP_KEY("Save your recovery key", SYNC_SETUP_SERVER),
    SYNC_MANUAL("Enter manually", SYNC)
}

data class SyncDraft(
    val server: String = "",
    val token: String = "",
    val graphId: String = "",
    val key: String = "",
    val generatedKey: String? = null,
    val hasTokenFromInvite: Boolean = false,
    val treeName: String = ""
)
