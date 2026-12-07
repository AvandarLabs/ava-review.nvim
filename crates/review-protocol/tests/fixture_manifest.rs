//! The vendored fixtures match the manifest, with no missing or extra files.
use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::process::Command;

fn fixture_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1")
}

fn collect_json_paths(directory: &Path, root: &Path, output: &mut BTreeSet<String>) {
    for entry in std::fs::read_dir(directory).expect("fixture dir is readable") {
        let path = entry.expect("entry is readable").path();
        if path.is_dir() {
            collect_json_paths(&path, root, output);
        } else if path
            .extension()
            .is_some_and(|extension| extension == "json")
        {
            let relative = path.strip_prefix(root).expect("under root");
            output.insert(relative.to_string_lossy().into_owned());
        }
    }
}

#[test]
fn every_vendored_file_matches_the_manifest_and_none_is_missing_or_extra() {
    let root = fixture_root();
    let manifest = std::fs::read_to_string(root.join("manifest.sha256")).expect("manifest");
    let mut listed = BTreeSet::new();
    for line in manifest.lines() {
        let (expected_hash, path) = line.split_once("  ").expect("`<hash>  <path>` lines");
        let output = Command::new("shasum")
            .args(["-a", "256", path])
            .env("LC_ALL", "C")
            .current_dir(&root)
            .output()
            .expect("shasum runs");
        let actual = String::from_utf8(output.stdout).expect("utf-8");
        assert_eq!(
            actual.split_whitespace().next(),
            Some(expected_hash),
            "{path} changed"
        );
        assert!(
            listed.insert(path.to_owned()),
            "duplicate manifest entry: {path}"
        );
    }
    let mut on_disk = BTreeSet::new();
    collect_json_paths(&root, &root, &mut on_disk);
    assert_eq!(listed, on_disk, "manifest and vendored files differ");
    let expected_count: usize = std::fs::read_to_string(root.join("fixture-count"))
        .expect("fixture count")
        .trim()
        .parse()
        .expect("valid fixture count");
    assert_eq!(listed.len(), expected_count, "fixture count changed");
    assert!(!listed.is_empty(), "manifest must not be empty");
}
