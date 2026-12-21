package dev.pith.android.data

import uniffi.pith_ffi.syncCleanRecoveryKey
import uniffi.pith_ffi.syncInviteLink
import uniffi.pith_ffi.syncNormalizeServerUrl
import uniffi.pith_ffi.syncReadInvite
import uniffi.pith_ffi.syncRecoveryKeyLength
import uniffi.pith_ffi.syncRecoveryKeyLines
import uniffi.pith_ffi.syncServerLabel

data class SyncInvite(
    val serverUrl: String,
    val graphId: String,
    val key: String,
    val token: String?
)

object SyncInviteCodec {
    fun encode(invite: SyncInvite): String = syncInviteLink(invite.serverUrl, invite.graphId, invite.key, invite.token)

    fun decode(raw: String): SyncInvite? =
        syncReadInvite(raw)?.let { SyncInvite(serverUrl = it.serverUrl, graphId = it.graphId, key = it.key, token = it.token) }
}

object RecoveryKeyText {
    val LENGTH: Int by lazy { syncRecoveryKeyLength().toInt() }

    fun clean(raw: String): String = syncCleanRecoveryKey(raw)

    fun lines(raw: String): String = syncRecoveryKeyLines(raw)
}

object ServerAddress {
    fun forField(url: String): String = syncServerLabel(url)

    fun resolve(field: String): String = syncNormalizeServerUrl(field)
}
