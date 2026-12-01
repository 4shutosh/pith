use std::sync::Arc;

use subtle::ConstantTimeEq;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AuthDecision {
    Allow,
    Unauthorized,
    Forbidden,
}

pub type AuthFn = Arc<dyn Fn(&str, &str) -> AuthDecision + Send + Sync>;

pub fn single_token_auth(expected_token: String) -> AuthFn {
    Arc::new(move |token: &str, _graph: &str| {
        let a = token.as_bytes();
        let b = expected_token.as_bytes();
        if a.len() == b.len() && bool::from(a.ct_eq(b)) {
            AuthDecision::Allow
        } else {
            AuthDecision::Unauthorized
        }
    })
}
