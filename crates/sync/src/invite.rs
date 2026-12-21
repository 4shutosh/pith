use crate::crypto::GraphKey;

pub const RECOVERY_KEY_LENGTH: usize = 52;

const INVITE_PREFIX: &str = "pith-sync://join?";
const DEFAULT_SCHEME: &str = "https://";
const KEY_GROUP: usize = 4;
const KEY_GROUPS_PER_LINE: usize = 4;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncInvite {
    pub server_url: String,
    pub graph_id: String,
    pub key: String,
    pub token: Option<String>,
}

pub fn encode_invite(server_url: &str, graph_id: &str, key: &str, token: Option<&str>) -> String {
    let base = format!(
        "{INVITE_PREFIX}server={}&graph={}&key={}",
        percent_encode(&normalize_server_url(server_url)),
        percent_encode(graph_id.trim()),
        clean_recovery_key(key)
    );
    match token.map(str::trim).filter(|token| !token.is_empty()) {
        Some(token) => format!("{base}&token={}", percent_encode(token)),
        None => base,
    }
}

pub fn decode_invite(raw: &str) -> Option<SyncInvite> {
    let trimmed = raw.trim();
    let prefix = trimmed.get(..INVITE_PREFIX.len())?;
    if !prefix.eq_ignore_ascii_case(INVITE_PREFIX) {
        return None;
    }
    let mut server = None;
    let mut graph = None;
    let mut key = None;
    let mut token = None;
    for pair in trimmed[INVITE_PREFIX.len()..].split('&') {
        let (name, value) = pair.split_once('=')?;
        let value = percent_decode(value)?;
        match name {
            "server" => server = Some(value),
            "graph" => graph = Some(value),
            "key" => key = Some(value),
            "token" => token = Some(value),
            _ => {}
        }
    }
    let server_url = normalize_server_url(&server?);
    let graph_id = uuid::Uuid::parse_str(graph?.trim()).ok()?.to_string();
    let key = clean_recovery_key(&key?);
    if server_url.is_empty() || GraphKey::from_grouped_base32(&key).is_err() {
        return None;
    }
    Some(SyncInvite {
        server_url,
        graph_id,
        key,
        token: token
            .map(|token| token.trim().to_string())
            .filter(|token| !token.is_empty()),
    })
}

pub fn clean_recovery_key(raw: &str) -> String {
    raw.chars()
        .map(|c| c.to_ascii_uppercase())
        .filter(|c| c.is_ascii_uppercase() || ('2'..='7').contains(c))
        .take(RECOVERY_KEY_LENGTH)
        .collect()
}

pub fn recovery_key_lines(raw: &str) -> String {
    let clean: Vec<char> = clean_recovery_key(raw).chars().collect();
    let groups: Vec<String> = clean
        .chunks(KEY_GROUP)
        .map(|group| group.iter().collect())
        .collect();
    groups
        .chunks(KEY_GROUPS_PER_LINE)
        .map(|line| line.join(" "))
        .collect::<Vec<_>>()
        .join("\n")
}

pub fn normalize_server_url(field: &str) -> String {
    let trimmed = field.trim().trim_end_matches('/');
    if trimmed.is_empty() || trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("{DEFAULT_SCHEME}{trimmed}")
    }
}

pub fn server_label(server_url: &str) -> String {
    let normalized = normalize_server_url(server_url);
    match normalized.get(..DEFAULT_SCHEME.len()) {
        Some(scheme) if scheme.eq_ignore_ascii_case(DEFAULT_SCHEME) => {
            normalized[DEFAULT_SCHEME.len()..].to_string()
        }
        _ => normalized,
    }
}

fn percent_encode(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn percent_decode(value: &str) -> Option<String> {
    let bytes = value.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' {
            let hex = value.get(index + 1..index + 3)?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            index += 3;
        } else {
            out.push(bytes[index]);
            index += 1;
        }
    }
    String::from_utf8(out).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    const KEY: &str = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ";
    const GRAPH: &str = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b";

    #[test]
    fn invite_encodes_server_graph_and_clean_key() {
        assert_eq!(
            encode_invite(
                "sync.example.com/",
                GRAPH,
                "abcd-efgh ijklmnopqrstuvwxyz234567abcdefghijklmnopqrsq",
                None
            ),
            "pith-sync://join?server=https%3A%2F%2Fsync.example.com&graph=0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b&key=ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ"
        );
    }

    #[test]
    fn invite_decodes_what_android_and_older_macs_wrote() {
        let android = "pith-sync://join?server=https%3A%2F%2Fsync.example.com%3A8443&graph=0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b&key=ABCD%20EFGH%20IJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ";
        assert_eq!(
            decode_invite(android),
            Some(SyncInvite {
                server_url: "https://sync.example.com:8443".to_string(),
                graph_id: GRAPH.to_string(),
                key: KEY.to_string(),
                token: None,
            })
        );
        let mac = "  PITH-SYNC://join?server=http://127.0.0.1:8080/&graph=0190A1B2-C3D4-7E5F-8A9B-0C1D2E3F4A5B&key=ABCD-EFGH-IJKL-MNOP-QRST-UVWX-YZ23-4567-ABCD-EFGH-IJKL-MNOP-QRSQ\n";
        assert_eq!(
            decode_invite(mac),
            Some(SyncInvite {
                server_url: "http://127.0.0.1:8080".to_string(),
                graph_id: GRAPH.to_string(),
                key: KEY.to_string(),
                token: None,
            })
        );
    }

    #[test]
    fn invite_rejects_other_links_and_incomplete_or_invalid_fields() {
        let valid_key = format!("key={KEY}");
        let cases = [
            "https://example.com/join?server=a&graph=b&key=c".to_string(),
            format!("pith-sync://join?graph={GRAPH}&{valid_key}"),
            format!("pith-sync://join?server=x&{valid_key}"),
            format!("pith-sync://join?server=x&graph=not-a-uuid&{valid_key}"),
            format!("pith-sync://join?server=x&graph={GRAPH}&key=ABCD"),
            format!("pith-sync://join?server=x%ZZ&graph={GRAPH}&{valid_key}"),
            "pith-sync://jo".to_string(),
        ];
        for case in cases {
            assert_eq!(decode_invite(&case), None, "{case}");
        }
    }

    #[test]
    fn invite_round_trips_through_encode_and_decode() {
        let link = encode_invite("http://10.0.0.2:8080", GRAPH, KEY, None);
        assert_eq!(
            decode_invite(&link),
            Some(SyncInvite {
                server_url: "http://10.0.0.2:8080".to_string(),
                graph_id: GRAPH.to_string(),
                key: KEY.to_string(),
                token: None,
            })
        );
    }

    #[test]
    fn invite_carries_the_server_password_when_given() {
        assert_eq!(
            encode_invite("sync.example.com", GRAPH, KEY, Some(" s3cret pass&more= ")),
            "pith-sync://join?server=https%3A%2F%2Fsync.example.com&graph=0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b&key=ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ&token=s3cret%20pass%26more%3D"
        );
        assert_eq!(
            encode_invite("sync.example.com", GRAPH, KEY, Some("   ")),
            "pith-sync://join?server=https%3A%2F%2Fsync.example.com&graph=0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b&key=ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ"
        );
    }

    #[test]
    fn invite_reads_the_server_password_and_ignores_an_empty_one() {
        let with_token = format!(
            "pith-sync://join?server=sync.example.com&graph={GRAPH}&key={KEY}&token=s3cret%20pass%26more%3D"
        );
        assert_eq!(
            decode_invite(&with_token),
            Some(SyncInvite {
                server_url: "https://sync.example.com".to_string(),
                graph_id: GRAPH.to_string(),
                key: KEY.to_string(),
                token: Some("s3cret pass&more=".to_string()),
            })
        );
        let empty_token =
            format!("pith-sync://join?server=sync.example.com&graph={GRAPH}&key={KEY}&token=%20");
        assert_eq!(
            decode_invite(&empty_token).map(|invite| invite.token),
            Some(None)
        );
    }

    #[test]
    fn recovery_key_is_cleaned_to_base32_and_capped() {
        assert_eq!(clean_recovery_key("ab-cd 01 89 ef"), "ABCDEF");
        assert_eq!(clean_recovery_key(&format!("{KEY}XYZ")), KEY);
    }

    #[test]
    fn recovery_key_lines_group_four_by_four() {
        assert_eq!(
            recovery_key_lines(KEY),
            "ABCD EFGH IJKL MNOP\nQRST UVWX YZ23 4567\nABCD EFGH IJKL MNOP\nQRSQ"
        );
        assert_eq!(recovery_key_lines("abcdef"), "ABCD EF");
        assert_eq!(recovery_key_lines(""), "");
    }

    #[test]
    fn server_url_gets_https_unless_a_scheme_is_given() {
        assert_eq!(
            normalize_server_url(" sync.example.com/ "),
            "https://sync.example.com"
        );
        assert_eq!(
            normalize_server_url("http://127.0.0.1:8080/"),
            "http://127.0.0.1:8080"
        );
        assert_eq!(normalize_server_url("   "), "");
    }

    #[test]
    fn server_label_hides_only_https() {
        assert_eq!(server_label("https://sync.example.com"), "sync.example.com");
        assert_eq!(
            server_label("HTTPS://sync.example.com/"),
            "sync.example.com"
        );
        assert_eq!(
            server_label("http://127.0.0.1:8080"),
            "http://127.0.0.1:8080"
        );
    }
}
