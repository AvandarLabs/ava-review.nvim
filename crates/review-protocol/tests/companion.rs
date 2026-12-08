use std::path::{Path, PathBuf};

use review_protocol::{
    codec::{DecodeOutcome, decode_guide_bytes},
    companion::{CompanionKind, MAX_TEXT_BYTES},
    identity::{AddressInputs, StateRootInputs, create_review_identity_from_inputs},
};

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

#[test]
fn every_valid_guide_fixture_decodes_to_a_typed_document() {
    for entry in std::fs::read_dir(root().join("guide/valid")).unwrap() {
        let path = entry.unwrap().path();
        assert!(
            matches!(
                decode_guide_bytes(&std::fs::read(&path).unwrap()),
                DecodeOutcome::Document(_)
            ),
            "{}",
            path.display()
        );
    }
    let bytes = std::fs::read(root().join("guide/valid/multi-group.json")).unwrap();
    let DecodeOutcome::Document(guide) = decode_guide_bytes(&bytes) else {
        panic!("decodes")
    };
    assert_eq!(
        (guide.comparison.as_str(), guide.groups.len()),
        ("develop", 2)
    );
    assert_eq!(guide.groups[0].ticket.as_deref(), Some("AVA-412"));
    assert!(guide.groups[1].ticket.is_none() && guide.groups[1].is_generated());
    assert_eq!(guide.groups[1].files[0].path, "pnpm-lock.yaml");
}

#[test]
fn every_invalid_guide_fixture_fails_with_its_expected_substring() {
    let expectations: serde_json::Value =
        serde_json::from_slice(&std::fs::read(root().join("invalid_expectations.json")).unwrap())
            .unwrap();
    for (file, expected) in expectations["guide"].as_object().unwrap() {
        let bytes = std::fs::read(root().join("guide/invalid").join(file)).unwrap();
        let message = match decode_guide_bytes(&bytes) {
            DecodeOutcome::Corrupt(message) => message,
            DecodeOutcome::Newer(version) => format!("file uses format version {version}"),
            DecodeOutcome::Document(_) => panic!("{file} decoded"),
        };
        assert!(
            message.contains(expected.as_str().unwrap()),
            "{file}: {message}"
        );
    }
}

#[test]
fn versions_and_unknown_fields_are_refused() {
    for bytes in [
        br#"{"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[]}"#.as_slice(),
        br#"{"version":1.5,"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[]}"#,
    ] {
        assert!(
            matches!(decode_guide_bytes(bytes), DecodeOutcome::Corrupt(message) if message.contains("version"))
        );
    }
    assert!(matches!(
        decode_guide_bytes(br#"{"version":2}"#),
        DecodeOutcome::Newer(2)
    ));
    let bytes = br#"{"version":1,"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[{"n":1,"kind":"feature","name":"Name","orient":"Orient","files":[],"extra":1}]}"#;
    assert!(
        matches!(decode_guide_bytes(bytes), DecodeOutcome::Corrupt(message) if message.contains("unknown field"))
    );
    let bytes = br#"{"version":1,"comparison":"main","generatedAt":"2026-12-07T10:00:00Z","groups":[{"n":1,"kind":"feature","name":"Name","orient":"Orient","files":[]}]}"#;
    let DecodeOutcome::Document(guide) = decode_guide_bytes(bytes) else {
        panic!("decodes")
    };
    assert!(guide.groups[0].ticket.is_none());
}

#[test]
fn companion_kinds_use_wire_names_and_review_directory_paths() {
    assert_eq!(
        serde_json::to_value(CompanionKind::TestPlan).unwrap(),
        serde_json::json!("testPlan")
    );
    let paths: Vec<PathBuf> = CompanionKind::ALL
        .iter()
        .map(|kind| kind.relative_path("b--dot-walkthrough.pdf"))
        .collect();
    assert_eq!(
        paths,
        [
            "guide.json",
            "guide.md",
            "summary.md",
            "test-plan.md",
            "walkthrough.md",
            "pdfs/b--dot-walkthrough.pdf"
        ]
        .map(PathBuf::from)
    );
    assert!(
        !CompanionKind::WalkthroughPdf.is_text()
            && CompanionKind::GuideJson.is_text()
            && !CompanionKind::GuideJson.is_markdown()
    );
    assert_eq!(MAX_TEXT_BYTES, 1_048_576);
}

#[test]
fn the_identity_names_the_exact_pdf_path() {
    let state = StateRootInputs {
        xdg_state_home: None,
        home: PathBuf::from("/home/test"),
    };
    let inputs = AddressInputs {
        repo_root: PathBuf::from("/repo"),
        common_git_dir: PathBuf::from("/repo/.git"),
        origin_url: None,
        branch: "feature/x".into(),
    };
    let identity = create_review_identity_from_inputs(&state, &inputs, ".").unwrap();
    assert_eq!(
        identity.companion_path(CompanionKind::WalkthroughPdf),
        identity.review_dir.join("pdfs").join(&identity.pdf_name)
    );
    assert_eq!(
        identity.companion_path(CompanionKind::Summary),
        identity.review_dir.join("summary.md")
    );
}
