//! Check format versions before interpreting a document's fields.

use serde_json::Value;

use crate::documents::VERSION;

/// Result of inspecting a protocol document version.
#[derive(Debug, PartialEq, Eq)]
pub enum EnvelopeStatus {
    /// The version can be read and written by this build.
    Supported,
    /// The envelope is missing or invalid.
    Invalid(String),
    /// The format requires a newer reader.
    Newer(u64),
}

/// Check the version field before decoding any v1 data.
#[must_use]
pub fn check_envelope_version(value: &Value) -> EnvelopeStatus {
    let Some(object) = value.as_object() else {
        return EnvelopeStatus::Invalid("top-level value must be a JSON object".into());
    };
    let version = object.get("version");
    match version.and_then(Value::as_u64) {
        Some(VERSION) => EnvelopeStatus::Supported,
        Some(version) if version > VERSION => EnvelopeStatus::Newer(version),
        Some(version) => invalid_version(version),
        None => version.and_then(Value::as_i64).map_or_else(
            || {
                EnvelopeStatus::Invalid(format!(
                    "missing or non-integer 'version' field (expected {VERSION})"
                ))
            },
            invalid_version,
        ),
    }
}

fn invalid_version(version: impl std::fmt::Display) -> EnvelopeStatus {
    EnvelopeStatus::Invalid(format!(
        "unsupported format version {version} (expected {VERSION})"
    ))
}

/// Explain why a newer file must be left untouched.
#[must_use]
pub fn newer_version_message(version: u64) -> String {
    format!(
        "file uses format version {version}, but this tool supports up to version {VERSION} (upgrade before writing)"
    )
}
