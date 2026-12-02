use std::collections::HashSet;

use pith_core::emoji::{CATALOG, is_shortcode_char, lookup, suggest};
use pith_core::parser::{
    CompletionContext, CompletionKind, apply_completion, completion_context, expand_emoji_shortcode,
};

#[test]
fn catalog_entries_have_valid_unique_names_and_non_empty_glyphs() {
    let mut seen = HashSet::new();
    for entry in CATALOG {
        assert!(!entry.shortcode.is_empty());
        assert!(!entry.glyph.is_empty());
        assert!(
            entry.shortcode.chars().all(is_shortcode_char),
            "invalid shortcode: {}",
            entry.shortcode
        );
        assert_eq!(entry.shortcode, entry.shortcode.to_ascii_lowercase());
        assert!(
            seen.insert(entry.shortcode),
            "duplicate shortcode: {}",
            entry.shortcode
        );
        for &alias in entry.aliases {
            assert!(!alias.is_empty());
            assert!(
                alias.chars().all(is_shortcode_char),
                "invalid alias: {alias}"
            );
            assert_eq!(alias, alias.to_ascii_lowercase());
            assert!(seen.insert(alias), "duplicate alias: {alias}");
        }
    }
}

#[test]
fn lookup_resolves_shortcodes_and_aliases_case_insensitively() {
    assert_eq!(lookup("fire").map(|e| e.glyph), Some("🔥"));
    assert_eq!(lookup("FIRE").map(|e| e.glyph), Some("🔥"));
    assert_eq!(lookup("+1").map(|e| e.glyph), Some("👍"));
    assert_eq!(lookup("thumbsup").map(|e| e.glyph), Some("👍"));
    assert_eq!(lookup("-1").map(|e| e.glyph), Some("👎"));
    assert_eq!(lookup("check").map(|e| e.glyph), Some("✅"));
    assert_eq!(lookup("t-rex").map(|e| e.glyph), Some("🦖"));
    assert_eq!(lookup(""), None);
    assert_eq!(lookup("not_a_real_emoji"), None);
}

#[test]
fn suggest_ranks_exact_then_alias_then_prefix_then_word_boundary() {
    let fire: Vec<&str> = suggest("fire", 5)
        .into_iter()
        .map(|e| e.shortcode)
        .collect();
    assert_eq!(fire, vec!["fire"]);

    let plus: Vec<&str> = suggest("+1", 5).into_iter().map(|e| e.shortcode).collect();
    assert_eq!(plus, vec!["thumbsup"]);

    let heart: Vec<&str> = suggest("heart", 5)
        .into_iter()
        .map(|e| e.shortcode)
        .collect();
    assert_eq!(heart[0], "heart");
    assert!(heart.contains(&"heartbeat"));
    assert!(heart.contains(&"heart_eyes"));

    let party: Vec<&str> = suggest("party", 3)
        .into_iter()
        .map(|e| e.shortcode)
        .collect();
    assert_eq!(party[0], "tada");
    assert_eq!(party[1], "partying_face");

    assert!(suggest("fire", 0).is_empty());
    assert!(suggest("zzzzz", 8).is_empty());
}

#[test]
fn completion_context_detects_emoji_triggers_and_ignores_non_triggers() {
    assert_eq!(
        completion_context(":fir", 4),
        Some(CompletionContext {
            kind: CompletionKind::Emoji,
            query: "fir".to_string(),
            start: 0,
            end: 4,
        })
    );
    assert_eq!(
        completion_context("ship it :rock", 13),
        Some(CompletionContext {
            kind: CompletionKind::Emoji,
            query: "rock".to_string(),
            start: 8,
            end: 13,
        })
    );
    assert_eq!(
        completion_context("(:+1", 4),
        Some(CompletionContext {
            kind: CompletionKind::Emoji,
            query: "+1".to_string(),
            start: 1,
            end: 4,
        })
    );
    assert_eq!(
        completion_context("see :t-rex later", 10),
        Some(CompletionContext {
            kind: CompletionKind::Emoji,
            query: "t-rex".to_string(),
            start: 4,
            end: 10,
        })
    );

    for (text, caret) in [
        (":", 1),
        ("hello :", 7),
        ("key::value", 10),
        ("std::vec", 8),
        ("14:05", 5),
        ("https://pith.app", 16),
        ("note:fire", 9),
        ("[[page :fire", 12),
        ("great :D", 8),
        ("ok :P", 5),
    ] {
        let ctx = completion_context(text, caret);
        assert_ne!(
            ctx.as_ref().map(|c| c.kind),
            Some(CompletionKind::Emoji),
            "unexpected emoji trigger for {text:?} at {caret}"
        );
    }
}

#[test]
fn apply_completion_replaces_emoji_trigger_with_glyph() {
    let ctx = completion_context("ship it :rock", 13).expect("emoji context");
    assert_eq!(
        apply_completion("ship it :rock", &ctx, "🚀"),
        ("ship it 🚀".to_string(), 9)
    );
    let mid = completion_context("a :fir b", 6).expect("emoji context");
    assert_eq!(
        apply_completion("a :fir b", &mid, "🔥"),
        ("a 🔥 b".to_string(), 3)
    );
}

#[test]
fn expand_emoji_shortcode_replaces_closed_shortcode_and_respects_boundaries() {
    assert_eq!(
        expand_emoji_shortcode(":fire:", 6),
        Some(("🔥".to_string(), 1))
    );
    assert_eq!(
        expand_emoji_shortcode("ship it :rocket: now", 16),
        Some(("ship it 🚀 now".to_string(), 9))
    );
    assert_eq!(
        expand_emoji_shortcode("café :+1:", 9),
        Some(("café 👍".to_string(), 6))
    );
    assert_eq!(
        expand_emoji_shortcode("(:tada:)", 7),
        Some(("(🎉)".to_string(), 2))
    );
    assert_eq!(expand_emoji_shortcode(":unknown_emoji:", 15), None);
    assert_eq!(expand_emoji_shortcode("key::fire:", 10), None);
    assert_eq!(expand_emoji_shortcode("foo:fire:", 9), None);
    assert_eq!(expand_emoji_shortcode("::", 2), None);
    assert_eq!(expand_emoji_shortcode(":fire", 5), None);
}
