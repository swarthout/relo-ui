//! Cache identity preserves JSON representation as well as language value.
//! In particular, -0.0 and 0.0 compare equal in expressions but have different
//! serialized sizes and can incur different expression resource charges.
use serde_json::{Map, Value};

pub(crate) fn value(a: &Value, b: &Value) -> bool {
    if std::ptr::eq(a, b) {
        return true;
    }
    match (a, b) {
        (Value::Number(a), Value::Number(b)) if a.is_f64() && b.is_f64() => {
            a.as_f64().unwrap().to_bits() == b.as_f64().unwrap().to_bits()
        }
        (Value::Array(a), Value::Array(b)) => {
            a.len() == b.len() && a.iter().zip(b).all(|(a, b)| value(a, b))
        }
        (Value::Object(a), Value::Object(b)) => record(a, b),
        _ => a == b,
    }
}
pub(crate) fn record(a: &Map<String, Value>, b: &Map<String, Value>) -> bool {
    // Shared immutable themes and scope values frequently compare to themselves.
    // Preserve representation-sensitive equality when their owners differ.
    std::ptr::eq(a, b)
        || a.len() == b.len() && a.iter().all(|(k, a)| b.get(k).is_some_and(|b| value(a, b)))
}
