//! Every vendored valid fixture passes and every invalid fixture fails with
//! its expected diagnostic substring (spec 11.2 "Schemas").

use std::path::{Path, PathBuf};

use review_protocol::validate::{
    DocumentKind, EnvelopeStatus, check_envelope_version, validate_document,
};
use serde_json::Value;

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

fn read_json(path: &Path) -> Value {
    serde_json::from_str(&std::fs::read_to_string(path).expect("readable")).expect("json")
}

fn kind_from_name(name: &str) -> DocumentKind {
    match name {
        "threads" => DocumentKind::Threads,
        "viewed" => DocumentKind::Viewed,
        _ => DocumentKind::Guide,
    }
}

/// Envelope errors first (a newer version is reported as `version <n>`),
/// then the cross-field validator, as the helper's read path does.
fn collect_diagnostics(kind: DocumentKind, value: &Value) -> Vec<String> {
    match check_envelope_version(value) {
        EnvelopeStatus::Newer(version) => vec![format!("file uses format version {version}")],
        EnvelopeStatus::Invalid(message) => vec![message],
        EnvelopeStatus::Supported => validate_document(kind, value),
    }
}

#[test]
fn every_valid_fixture_validates() {
    for kind in ["threads", "viewed", "guide"] {
        for entry in std::fs::read_dir(root().join(kind).join("valid")).expect("dir") {
            let path = entry.expect("entry").path();
            let diagnostics = collect_diagnostics(kind_from_name(kind), &read_json(&path));
            assert!(
                diagnostics.is_empty(),
                "{}: {diagnostics:?}",
                path.display()
            );
        }
    }
}

#[test]
fn every_invalid_fixture_fails_with_its_expected_substring() {
    let expectations = read_json(&root().join("invalid_expectations.json"));
    for (kind, cases) in expectations.as_object().expect("object") {
        for (file_name, expected) in cases.as_object().expect("object") {
            let path = root().join(kind).join("invalid").join(file_name);
            let diagnostics =
                collect_diagnostics(kind_from_name(kind), &read_json(&path)).join("; ");
            let substring = expected.as_str().expect("string");
            assert!(
                diagnostics.contains(substring),
                "{kind}/{file_name}: expected {substring:?} in {diagnostics:?}"
            );
        }
    }
}

#[test]
fn guide_validation_covers_duplicates_and_unsafe_paths() {
    let base = root().join("guide/invalid");
    for (file_name, substring) in [
        ("duplicate-file-path.json", "duplicate file path"),
        ("duplicate-group-number.json", "duplicate group number"),
        ("unsafe-path.json", "safe repo-relative path"),
    ] {
        let diagnostics =
            validate_document(DocumentKind::Guide, &read_json(&base.join(file_name))).join("; ");
        assert!(
            diagnostics.contains(substring),
            "{file_name}: {diagnostics}"
        );
    }
}

use review_protocol::codec::{
    DecodeOutcome, decode_threads_bytes, decode_viewed_bytes, encode_threads_document,
};
use review_protocol::documents::{threads::ThreadsDocument, viewed::ViewedStateValue};

#[test]
fn viewed_files_keep_disk_order_and_resolve_duplicates_like_python() {
    let bytes = br#"{"version":1,"files":{
        "b.rs":{"state":"VIEWED","contentHash":null,"updatedAt":"2026-12-07T10:00:00Z","source":"local"},
        "a.rs":{"state":"UNVIEWED","contentHash":null,"updatedAt":"2026-12-07T10:00:00Z","source":"local"},
        "b.rs":{"state":"DISMISSED","contentHash":"deleted","updatedAt":"2026-12-07T11:00:00Z","source":"github"}}}"#;
    let DecodeOutcome::Document(document) = decode_viewed_bytes(bytes) else {
        panic!("decodes")
    };
    let order: Vec<&str> = document.files.iter().map(|(path, _)| path).collect();
    assert_eq!(order, ["b.rs", "a.rs"]);
    assert_eq!(
        document.files.get("b.rs").expect("b").state,
        ViewedStateValue::Dismissed
    );
}

#[test]
fn newer_versions_and_corrupt_bytes_have_distinct_decode_outcomes() {
    assert!(matches!(
        decode_threads_bytes(br#"{"version":2,"threads":[]}"#),
        DecodeOutcome::Newer(2)
    ));
    assert!(
        matches!(decode_threads_bytes(br#"{"threads":[]}"#), DecodeOutcome::Corrupt(message) if message.contains("version"))
    );
    assert!(matches!(
        decode_threads_bytes(b"{not json"),
        DecodeOutcome::Corrupt(_)
    ));
    assert!(
        matches!(decode_threads_bytes(br#"{"version":0,"threads":[]}"#), DecodeOutcome::Corrupt(message) if message.contains("version 0"))
    );
}

#[test]
fn encoding_is_pretty_two_space_json_with_one_trailing_newline() {
    let bytes = encode_threads_document(&ThreadsDocument {
        version: 1,
        threads: Vec::new(),
    })
    .expect("valid");
    assert_eq!(
        String::from_utf8(bytes).unwrap(),
        "{\n  \"version\": 1,\n  \"threads\": []\n}\n"
    );
}
