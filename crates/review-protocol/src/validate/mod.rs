//! Canonical v1 validation independent of viewer and filesystem.

mod envelope;
mod guide;
mod threads;
mod viewed;

use serde_json::{Map, Value};

use crate::{addressing::strip_python_whitespace, timestamp::is_valid_timestamp};

pub use envelope::{EnvelopeStatus, check_envelope_version, newer_version_message};

/// Shared file whose rules are being checked.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DocumentKind {
    /// Local threads and messages.
    Threads,
    /// Per-file viewed marks.
    Viewed,
    /// Structured review guide.
    Guide,
}

/// Collect v1 validation errors, checking the version before the contents.
#[must_use]
pub fn validate_document(kind: DocumentKind, value: &Value) -> Vec<String> {
    match check_envelope_version(value) {
        EnvelopeStatus::Supported => (),
        EnvelopeStatus::Invalid(error) => return vec![error],
        EnvelopeStatus::Newer(version) => return vec![newer_version_message(version)],
    }
    let mut errors = Vec::new();
    if let Some(root) = value.as_object() {
        match kind {
            DocumentKind::Threads => threads::validate(root, &mut errors),
            DocumentKind::Viewed => viewed::validate(root, &mut errors),
            DocumentKind::Guide => guide::validate(root, &mut errors),
        }
    }
    errors
}

fn check_keys(
    fields: &Map<String, Value>,
    allowed: &[&str],
    location: &str,
    errors: &mut Vec<String>,
) {
    for key in fields.keys().filter(|key| !allowed.contains(&key.as_str())) {
        errors.push(format!("{location}: unknown field '{key}'"));
    }
}

fn check(valid: bool, location: &str, requirement: &str, errors: &mut Vec<String>) {
    if !valid {
        errors.push(format!("{location}: {requirement}"));
    }
}

fn nonempty(value: Option<&Value>) -> Option<&str> {
    value
        .and_then(Value::as_str)
        .filter(|text| !strip_python_whitespace(text).is_empty())
}

fn is_timestamp(value: Option<&Value>) -> bool {
    value
        .and_then(Value::as_str)
        .is_some_and(is_valid_timestamp)
}

fn is_enum(value: Option<&Value>, variants: &[&str]) -> bool {
    value
        .and_then(Value::as_str)
        .is_some_and(|value| variants.contains(&value))
}

fn positive_integer(value: Option<&Value>) -> Option<u64> {
    value.and_then(Value::as_u64).filter(|number| *number > 0)
}

fn missing_or_null(value: Option<&Value>) -> bool {
    value.is_none_or(Value::is_null)
}
