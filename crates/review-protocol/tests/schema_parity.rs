//! The vendored Draft 2020-12 schemas accept every valid fixture, and each
//! invalid fixture fails at the layer that defines its rule: the schema for
//! structural constraints, the Rust validator for cross-field invariants.

use std::path::{Path, PathBuf};

use review_protocol::validate::{DocumentKind, validate_document};
use serde_json::Value;

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

fn read_json(path: &Path) -> Value {
    serde_json::from_str(&std::fs::read_to_string(path).expect("readable")).expect("json")
}

fn build_validator(kind: &str) -> jsonschema::Validator {
    let schema = read_json(&root().join("schemas").join(format!("{kind}.schema.json")));
    jsonschema::draft202012::options()
        .should_validate_formats(true)
        .build(&schema)
        .expect("schema compiles")
}

/// Invalid fixtures the schema itself rejects.
const SCHEMA_LAYER: &[(&str, &str)] = &[
    ("threads", "diff-anchor-with-file.json"),
    ("threads", "empty-body.json"),
    ("threads", "file-anchor-with-lines.json"),
    ("threads", "future-version.json"),
    ("threads", "invalid-timestamp.json"),
    ("threads", "missing-version.json"),
    ("threads", "unknown-property.json"),
    ("threads", "unsafe-path.json"),
    ("viewed", "bad-content-hash.json"),
    ("viewed", "bad-state.json"),
    ("viewed", "future-version.json"),
    ("viewed", "unknown-property.json"),
    ("viewed", "unsafe-path.json"),
    ("guide", "future-version.json"),
    ("guide", "unknown-property.json"),
    ("guide", "unsafe-path.json"),
];

/// Invalid fixtures the schema accepts and only the cross-field validator rejects.
const CROSS_FIELD_LAYER: &[(&str, &str, DocumentKind)] = &[
    (
        "threads",
        "duplicate-message-id.json",
        DocumentKind::Threads,
    ),
    ("threads", "duplicate-thread-id.json", DocumentKind::Threads),
    (
        "threads",
        "line-mismatched-bounds.json",
        DocumentKind::Threads,
    ),
    ("threads", "reversed-range.json", DocumentKind::Threads),
    ("guide", "duplicate-file-path.json", DocumentKind::Guide),
    ("guide", "duplicate-group-number.json", DocumentKind::Guide),
];

#[test]
fn the_schemas_accept_every_valid_fixture_with_format_checking() {
    for kind in ["threads", "viewed", "guide"] {
        let validator = build_validator(kind);
        for entry in std::fs::read_dir(root().join(kind).join("valid")).expect("dir") {
            let path = entry.expect("entry").path();
            let errors: Vec<String> = validator
                .iter_errors(&read_json(&path))
                .map(|error| error.to_string())
                .collect();
            assert!(errors.is_empty(), "{}: {errors:?}", path.display());
        }
    }
}

#[test]
fn schema_layer_fixtures_fail_the_schema() {
    for (kind, file_name) in SCHEMA_LAYER {
        let instance = read_json(&root().join(kind).join("invalid").join(file_name));
        assert!(
            !build_validator(kind).is_valid(&instance),
            "{kind}/{file_name} should fail the schema"
        );
    }
}

#[test]
fn cross_field_fixtures_pass_the_schema_and_fail_the_rust_validator() {
    for (kind, file_name, document_kind) in CROSS_FIELD_LAYER {
        let instance = read_json(&root().join(kind).join("invalid").join(file_name));
        assert!(
            build_validator(kind).is_valid(&instance),
            "{kind}/{file_name} is structurally valid"
        );
        assert!(
            !validate_document(*document_kind, &instance).is_empty(),
            "{kind}/{file_name} needs a cross-field error"
        );
    }
}

#[test]
fn every_invalid_fixture_is_classified_in_exactly_one_layer() {
    let expectations = read_json(&root().join("invalid_expectations.json"));
    let expected = expectations
        .as_object()
        .unwrap()
        .iter()
        .flat_map(|(kind, cases)| {
            cases
                .as_object()
                .unwrap()
                .keys()
                .map(move |name| (kind.as_str(), name.as_str()))
        })
        .collect::<std::collections::BTreeSet<_>>();
    let classified = SCHEMA_LAYER
        .iter()
        .copied()
        .chain(
            CROSS_FIELD_LAYER
                .iter()
                .map(|(kind, name, _)| (*kind, *name)),
        )
        .collect::<std::collections::BTreeSet<_>>();
    assert_eq!(
        classified.len(),
        SCHEMA_LAYER.len() + CROSS_FIELD_LAYER.len()
    );
    assert_eq!(expected, classified);
}
