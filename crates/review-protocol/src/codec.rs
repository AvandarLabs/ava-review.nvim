//! Decode versioned protocol files and encode validated state.

use anyhow::{Context, Result, bail};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::Value;

use crate::{
    documents::{guide::GuideDocument, threads::ThreadsDocument, viewed::ViewedDocument},
    validate::{DocumentKind, EnvelopeStatus, check_envelope_version, validate_document},
};

/// Outcome of reading a shared file without changing it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DecodeOutcome<T> {
    /// The validated document.
    Document(T),
    /// A diagnostic explaining why the bytes cannot be used.
    Corrupt(String),
    /// A newer format that must be preserved.
    Newer(u64),
}

/// Read and validate a structured guide.
#[must_use]
pub fn decode_guide_bytes(bytes: &[u8]) -> DecodeOutcome<GuideDocument> {
    decode(bytes, DocumentKind::Guide, serde_json::from_value)
}

/// Read and validate local threads.
#[must_use]
pub fn decode_threads_bytes(bytes: &[u8]) -> DecodeOutcome<ThreadsDocument> {
    decode(bytes, DocumentKind::Threads, serde_json::from_value)
}

/// Read and validate viewed state, preserving file key order.
#[must_use]
pub fn decode_viewed_bytes(bytes: &[u8]) -> DecodeOutcome<ViewedDocument> {
    decode(bytes, DocumentKind::Viewed, |_| {
        serde_json::from_slice(bytes)
    })
}

fn decode<T: DeserializeOwned>(
    bytes: &[u8],
    kind: DocumentKind,
    deserialize: impl FnOnce(Value) -> serde_json::Result<T>,
) -> DecodeOutcome<T> {
    let value: Value = match serde_json::from_slice(bytes) {
        Ok(value) => value,
        Err(error) => return DecodeOutcome::Corrupt(format!("invalid JSON: {error}")),
    };
    match check_envelope_version(&value) {
        EnvelopeStatus::Supported => (),
        EnvelopeStatus::Invalid(message) => return DecodeOutcome::Corrupt(message),
        EnvelopeStatus::Newer(version) => return DecodeOutcome::Newer(version),
    }
    let errors = validate_document(kind, &value);
    if !errors.is_empty() {
        return DecodeOutcome::Corrupt(errors.join("; "));
    }
    match deserialize(value) {
        Ok(document) => DecodeOutcome::Document(document),
        Err(error) => DecodeOutcome::Corrupt(error.to_string()),
    }
}

/// Encode fully validated local threads.
pub fn encode_threads_document(document: &ThreadsDocument) -> Result<Vec<u8>> {
    encode(document, DocumentKind::Threads)
}

/// Encode fully validated viewed state in its stored file order.
pub fn encode_viewed_document(document: &ViewedDocument) -> Result<Vec<u8>> {
    encode(document, DocumentKind::Viewed)
}

fn encode(document: &impl Serialize, kind: DocumentKind) -> Result<Vec<u8>> {
    let value =
        serde_json::to_value(document).context("serializing review state for validation")?;
    let errors = validate_document(kind, &value);
    if !errors.is_empty() {
        bail!("{}", errors.join("; "));
    }
    let mut bytes = serde_json::to_vec_pretty(document).context("encoding review state")?;
    bytes.push(b'\n');
    Ok(bytes)
}
