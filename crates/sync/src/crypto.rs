use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use data_encoding::BASE32_NOPAD;
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use pith_core::{Id, SyncEntry, decode_entry, encode_entry};
use rand::RngCore;
use serde_json::Value;
use sha2::{Digest, Sha256};

use crate::error::{Result, SyncError};

pub const ENVELOPE_VERSION: u8 = 0x01;
const ENC_INFO: &[u8] = b"pith-sync-v1-enc";
const MAC_INFO: &[u8] = b"pith-sync-v1-mac";
const NONCE_LEN: usize = 24;

#[derive(Clone, PartialEq, Eq)]
pub struct GraphKey([u8; 32]);

impl std::fmt::Debug for GraphKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("GraphKey([redacted])")
    }
}

impl GraphKey {
    pub fn generate() -> Self {
        let mut bytes = [0u8; 32];
        rand::rngs::OsRng.fill_bytes(&mut bytes);
        Self(bytes)
    }

    pub fn from_bytes(bytes: [u8; 32]) -> Self {
        Self(bytes)
    }

    pub fn as_bytes(&self) -> &[u8; 32] {
        &self.0
    }

    pub fn to_grouped_base32(&self) -> String {
        let raw = BASE32_NOPAD.encode(&self.0);
        let mut out = String::with_capacity(raw.len() + raw.len() / 4);
        for (i, ch) in raw.chars().enumerate() {
            if i > 0 && i % 4 == 0 {
                out.push('-');
            }
            out.push(ch);
        }
        out
    }

    pub fn from_grouped_base32(input: &str) -> Result<Self> {
        let cleaned: String = input
            .chars()
            .filter(|c| !c.is_whitespace() && *c != '-')
            .map(|c| c.to_ascii_uppercase())
            .collect();
        let decoded = BASE32_NOPAD
            .decode(cleaned.as_bytes())
            .map_err(|e| SyncError::InvalidKey(e.to_string()))?;
        let arr: [u8; 32] = decoded
            .try_into()
            .map_err(|_| SyncError::InvalidKey("expected 32-byte graph key".to_string()))?;
        Ok(Self(arr))
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct DerivedKeys {
    pub enc_key: [u8; 32],
    pub mac_key: [u8; 32],
}

pub fn derive_keys(key: &GraphKey, graph_id: Id) -> Result<DerivedKeys> {
    let hk = Hkdf::<Sha256>::new(Some(graph_id.as_bytes().as_slice()), key.as_bytes());
    let mut enc_key = [0u8; 32];
    let mut mac_key = [0u8; 32];
    hk.expand(ENC_INFO, &mut enc_key)
        .map_err(|_| SyncError::InvalidKey("hkdf enc expansion failed".to_string()))?;
    hk.expand(MAC_INFO, &mut mac_key)
        .map_err(|_| SyncError::InvalidKey("hkdf mac expansion failed".to_string()))?;
    Ok(DerivedKeys { enc_key, mac_key })
}

pub fn hash_body(body: &[u8]) -> [u8; 32] {
    let digest = Sha256::digest(body);
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

pub fn encode_hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        use std::fmt::Write;
        let _ = write!(&mut out, "{b:02x}");
    }
    out
}

pub fn decode_hex_32(hex: &str) -> Result<[u8; 32]> {
    if hex.len() != 64 {
        return Err(SyncError::LogTampered(
            "invalid 32-byte hex length".to_string(),
        ));
    }
    let mut out = [0u8; 32];
    for (i, slot) in out.iter_mut().enumerate() {
        let byte_str = &hex[i * 2..i * 2 + 2];
        *slot = u8::from_str_radix(byte_str, 16)
            .map_err(|_| SyncError::LogTampered("invalid hex byte".to_string()))?;
    }
    Ok(out)
}

fn entry_aad(graph_id: Id, entry_id: Id) -> [u8; 32] {
    let mut aad = [0u8; 32];
    aad[0..16].copy_from_slice(graph_id.as_bytes());
    aad[16..32].copy_from_slice(entry_id.as_bytes());
    aad
}

fn snapshot_aad(graph_id: Id, seq: i64) -> [u8; 32] {
    let mut aad = [0u8; 32];
    aad[0..16].copy_from_slice(graph_id.as_bytes());
    aad[16..24].copy_from_slice(b"snapshot");
    aad[24..32].copy_from_slice(&(seq as u64).to_be_bytes());
    aad
}

pub fn encrypt_raw_with_nonce(
    enc_key: &[u8; 32],
    nonce: &[u8; NONCE_LEN],
    aad: &[u8],
    plaintext: &[u8],
) -> Result<Vec<u8>> {
    let cipher = XChaCha20Poly1305::new(enc_key.into());
    let ciphertext = cipher
        .encrypt(
            XNonce::from_slice(nonce),
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| SyncError::LogTampered("encryption failed".to_string()))?;
    let mut out = Vec::with_capacity(1 + NONCE_LEN + ciphertext.len());
    out.push(ENVELOPE_VERSION);
    out.extend_from_slice(nonce);
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

pub fn decrypt_raw(enc_key: &[u8; 32], aad: &[u8], body: &[u8]) -> Result<Vec<u8>> {
    if body.is_empty() {
        return Err(SyncError::LogTampered("empty envelope body".to_string()));
    }
    let version = body[0];
    if version != ENVELOPE_VERSION {
        return Err(SyncError::FormatTooNew(u32::from(version)));
    }
    if body.len() < 1 + NONCE_LEN + 16 {
        return Err(SyncError::LogTampered(
            "truncated envelope body".to_string(),
        ));
    }
    let nonce = XNonce::from_slice(&body[1..1 + NONCE_LEN]);
    let ciphertext = &body[1 + NONCE_LEN..];
    let cipher = XChaCha20Poly1305::new(enc_key.into());
    cipher
        .decrypt(
            nonce,
            Payload {
                msg: ciphertext,
                aad,
            },
        )
        .map_err(|_| SyncError::LogTampered("aead tag verification failed".to_string()))
}

pub fn encrypt_entry_with_nonce(
    keys: &DerivedKeys,
    graph_id: Id,
    entry: &SyncEntry,
    prev_hash: &[u8; 32],
    nonce: &[u8; NONCE_LEN],
) -> Result<Vec<u8>> {
    let encoded = encode_entry(entry)?;
    let mut value: Value = serde_json::from_str(&encoded)?;
    let obj = value
        .as_object_mut()
        .ok_or_else(|| SyncError::LogTampered("entry json is not an object".to_string()))?;
    obj.insert(
        "prev_hash".to_string(),
        Value::String(encode_hex(prev_hash)),
    );
    let plaintext = serde_json::to_vec(&value)?;
    let aad = entry_aad(graph_id, entry.id());
    encrypt_raw_with_nonce(&keys.enc_key, nonce, &aad, &plaintext)
}

pub fn encrypt_entry(
    keys: &DerivedKeys,
    graph_id: Id,
    entry: &SyncEntry,
    prev_hash: &[u8; 32],
) -> Result<Vec<u8>> {
    let mut nonce = [0u8; NONCE_LEN];
    rand::rngs::OsRng.fill_bytes(&mut nonce);
    encrypt_entry_with_nonce(keys, graph_id, entry, prev_hash, &nonce)
}

pub fn decrypt_entry(
    keys: &DerivedKeys,
    graph_id: Id,
    entry_id: Id,
    body: &[u8],
    expected_prev_hash: &[u8; 32],
) -> Result<(SyncEntry, [u8; 32])> {
    let aad = entry_aad(graph_id, entry_id);
    let plaintext = decrypt_raw(&keys.enc_key, &aad, body)?;
    let value: Value = serde_json::from_slice(&plaintext)
        .map_err(|e| SyncError::LogTampered(format!("entry json corrupt: {e}")))?;
    let prev_hex = value
        .get("prev_hash")
        .and_then(Value::as_str)
        .ok_or_else(|| SyncError::LogTampered("missing prev_hash in entry".to_string()))?;
    let prev_hash = decode_hex_32(prev_hex)?;
    if &prev_hash != expected_prev_hash {
        return Err(SyncError::LogTampered(
            "prev_hash chain mismatch".to_string(),
        ));
    }
    let raw_str = std::str::from_utf8(&plaintext)
        .map_err(|e| SyncError::LogTampered(format!("entry utf8 invalid: {e}")))?;
    let entry = decode_entry(raw_str).map_err(|err| match err {
        pith_core::Error::SyncFormatTooNew(v) => SyncError::FormatTooNew(v),
        other => SyncError::Core(other),
    })?;
    if entry.id() != entry_id {
        return Err(SyncError::LogTampered(
            "entry id does not match envelope id".to_string(),
        ));
    }
    Ok((entry, hash_body(body)))
}

pub fn encrypt_snapshot(
    keys: &DerivedKeys,
    graph_id: Id,
    seq: i64,
    raw_snapshot: &[u8],
) -> Result<Vec<u8>> {
    let compressed =
        zstd::encode_all(raw_snapshot, 3).map_err(|e| SyncError::Compression(e.to_string()))?;
    let mut nonce = [0u8; NONCE_LEN];
    rand::rngs::OsRng.fill_bytes(&mut nonce);
    let aad = snapshot_aad(graph_id, seq);
    encrypt_raw_with_nonce(&keys.enc_key, &nonce, &aad, &compressed)
}

pub fn decrypt_snapshot(
    keys: &DerivedKeys,
    graph_id: Id,
    seq: i64,
    body: &[u8],
) -> Result<Vec<u8>> {
    let aad = snapshot_aad(graph_id, seq);
    let compressed = decrypt_raw(&keys.enc_key, &aad, body)?;
    zstd::decode_all(compressed.as_slice()).map_err(|e| SyncError::Compression(e.to_string()))
}

pub fn checkpoint_mac(
    mac_key: &[u8; 32],
    graph_id: Id,
    seq: i64,
    canonical_state: &[u8],
) -> Result<[u8; 32]> {
    let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(mac_key)
        .map_err(|_| SyncError::InvalidKey("hmac key init failed".to_string()))?;
    mac.update(graph_id.as_bytes());
    mac.update(&(seq as u64).to_be_bytes());
    mac.update(canonical_state);
    let bytes = mac.finalize().into_bytes();
    let mut out = [0u8; 32];
    out.copy_from_slice(&bytes);
    Ok(out)
}
