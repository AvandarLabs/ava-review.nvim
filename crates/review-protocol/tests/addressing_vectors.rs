//! Every `paths.json` vector from the vendored M1 fixtures.

use std::path::{Path, PathBuf};

use review_protocol::addressing::{
    ScopeKind, build_repo_key, build_scope_parts, origin::parse_origin_owner_repo, slugify,
    strip_python_whitespace,
};
use review_protocol::identity::{
    AddressInputs, StateRootInputs, create_review_identity_from_inputs,
};
use serde_json::Value;

fn load_vectors() -> Value {
    let path =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/review-protocol-v1/paths.json");
    serde_json::from_str(&std::fs::read_to_string(path).expect("paths.json")).expect("json")
}

#[test]
fn slugify_matches_the_vendored_expected_slugs() {
    for case in load_vectors()["slugifyCases"].as_array().expect("array") {
        let max_len = usize::try_from(case["maxLen"].as_u64().expect("maxLen")).expect("fits");
        let actual = slugify(
            case["input"].as_str().expect("input"),
            max_len,
            case["fallback"].as_str().expect("fallback"),
        );
        assert_eq!(
            actual,
            case["expected"].as_str().expect("expected"),
            "{case}"
        );
    }
}

#[test]
fn origin_urls_match_vendored_owner_and_repo_pairs() {
    for case in load_vectors()["originUrlCases"].as_array().expect("array") {
        let actual = parse_origin_owner_repo(case["url"].as_str().expect("url"));
        let expected = case["expected"].as_array().map(|pair| {
            (
                pair[0].as_str().expect("owner").to_owned(),
                pair[1].as_str().expect("repo").to_owned(),
            )
        });
        assert_eq!(actual, expected, "{case}");
    }
}

#[test]
fn review_identities_match_vendored_path_components() {
    for case in load_vectors()["reviewPathCases"].as_array().expect("array") {
        let state = StateRootInputs {
            xdg_state_home: case["xdgStateHome"].as_str().map(PathBuf::from),
            home: PathBuf::from(case["home"].as_str().expect("home")),
        };
        let inputs = AddressInputs {
            repo_root: PathBuf::from("/unused/by/the/constructor"),
            common_git_dir: PathBuf::from(case["commonGitDir"].as_str().expect("commonGitDir")),
            origin_url: case["originUrl"].as_str().map(str::to_owned),
            branch: case["branch"].as_str().expect("branch").to_owned(),
        };
        let identity = create_review_identity_from_inputs(
            &state,
            &inputs,
            case["comparison"].as_str().expect("comparison"),
        )
        .expect("identity");
        let name = case["name"].as_str().expect("name");
        assert_eq!(
            identity.repo_key,
            case["expectedRepoKey"].as_str().expect("repo key"),
            "{name}"
        );
        assert_eq!(
            identity.branch_key,
            case["expectedBranchKey"].as_str().expect("branch key"),
            "{name}"
        );
        assert_eq!(
            identity.scope_key,
            case["expectedScopeKey"].as_str().expect("scope key"),
            "{name}"
        );
        assert_eq!(
            identity.scope_slug,
            case["expectedScopeSlug"].as_str().expect("scope slug"),
            "{name}"
        );
        assert_eq!(
            identity.pdf_name,
            case["expectedPdfName"].as_str().expect("pdf name"),
            "{name}"
        );
        assert_eq!(
            identity.review_dir,
            PathBuf::from(case["expectedReviewDir"].as_str().expect("dir")),
            "{name}"
        );
    }
}

#[test]
fn python_strip_trims_the_python_whitespace_set_only() {
    assert_eq!(strip_python_whitespace("\u{1c}\u{1f} main\u{a0}\n"), "main");
    assert_eq!(strip_python_whitespace("\u{200b}main"), "\u{200b}main");
}

#[test]
fn the_dot_git_rule_follows_the_helper_not_the_spec_prose() {
    // A separate Git dir whose basename is not `.git` names the repo by its own basename.
    let key = build_repo_key(None, Path::new("/srv/git/widgets.git")).expect("utf-8");
    assert_eq!(key.rsplit_once('-').unwrap().0, "_local/widgets-git");
    let key = build_repo_key(None, Path::new("/work/widgets/.git")).expect("utf-8");
    assert_eq!(key.rsplit_once('-').unwrap().0, "_local/widgets");
}

#[test]
fn scope_parts_cover_the_four_scopes_and_trim_with_python_rules() {
    assert_eq!(build_scope_parts(" . ").expect("dot").scope_key, "dot");
    assert_eq!(
        build_scope_parts("working").expect("working").kind,
        ScopeKind::Working
    );
    assert_eq!(
        build_scope_parts("staged").expect("staged").scope_slug,
        "staged"
    );
    let parts = build_scope_parts("\u{1c}origin/main").expect("ref");
    assert_eq!(parts.comparison, "origin/main");
    assert_eq!(parts.kind, ScopeKind::BaseRef);
    assert!(build_scope_parts(" \u{a0} ").is_err());
}

#[test]
fn a_non_utf8_common_dir_is_refused_by_name() {
    use std::os::unix::ffi::OsStrExt;
    let path = Path::new(std::ffi::OsStr::from_bytes(b"/work/\xff/.git"));
    let error = build_repo_key(None, path).expect_err("refused").to_string();
    assert!(
        error.contains("requires UTF-8") && error.contains("/work/"),
        "{error}"
    );
}

#[test]
fn origin_parsing_uses_python_unicode_digit_and_whitespace_classes() {
    // U+0663 ARABIC-INDIC DIGIT THREE is `\d` in Python `re`.
    assert_eq!(
        parse_origin_owner_repo("https://host:\u{663}/octo/widgets"),
        Some(("octo".into(), "widgets".into()))
    );
    // U+2028 is `\s` in Python, so it may not appear in the authority.
    assert_eq!(
        parse_origin_owner_repo("https://ho\u{2028}st/octo/widgets"),
        None
    );
    // userinfo may hold a colon only through the userinfo branch.
    assert_eq!(
        parse_origin_owner_repo("https://user:pass@host/Octo/Widgets.git"),
        Some(("octo".into(), "widgets".into()))
    );
    // A URL form that matched but has three segments never falls back to SCP.
    assert_eq!(
        parse_origin_owner_repo("https://gitlab.com/group/sub/repo.git"),
        None
    );
    // SCP: the path after the first colon may not start with a slash.
    assert_eq!(parse_origin_owner_repo("host:/octo/widgets"), None);
}
