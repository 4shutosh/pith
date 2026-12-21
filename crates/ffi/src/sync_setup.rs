#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct FfiSyncInvite {
    pub server_url: String,
    pub graph_id: String,
    pub key: String,
    pub token: Option<String>,
}

#[uniffi::export]
pub fn sync_invite_link(
    server_url: String,
    graph_id: String,
    key: String,
    token: Option<String>,
) -> String {
    pith_sync::encode_invite(&server_url, &graph_id, &key, token.as_deref())
}

#[uniffi::export]
pub fn sync_read_invite(raw: String) -> Option<FfiSyncInvite> {
    pith_sync::decode_invite(&raw).map(|invite| FfiSyncInvite {
        server_url: invite.server_url,
        graph_id: invite.graph_id,
        key: invite.key,
        token: invite.token,
    })
}

#[uniffi::export]
pub fn sync_recovery_key_length() -> u32 {
    pith_sync::RECOVERY_KEY_LENGTH as u32
}

#[uniffi::export]
pub fn sync_clean_recovery_key(raw: String) -> String {
    pith_sync::clean_recovery_key(&raw)
}

#[uniffi::export]
pub fn sync_recovery_key_lines(raw: String) -> String {
    pith_sync::recovery_key_lines(&raw)
}

#[uniffi::export]
pub fn sync_normalize_server_url(field: String) -> String {
    pith_sync::normalize_server_url(&field)
}

#[uniffi::export]
pub fn sync_server_label(server_url: String) -> String {
    pith_sync::server_label(&server_url)
}
