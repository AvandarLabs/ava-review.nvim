use super::*;

#[test]
fn view_args_pin_the_repository_when_known() {
    let forge = GhForge::new(PathBuf::from("."), Some("octo/widgets".into()));
    assert_eq!(
        forge.view_args(7),
        [
            "pr",
            "view",
            "7",
            "--json",
            pr::PR_FIELDS,
            "--repo",
            "octo/widgets"
        ]
    );
    let local = GhForge::new(PathBuf::from("."), None);
    assert_eq!(
        local.view_args(7),
        ["pr", "view", "7", "--json", pr::PR_FIELDS]
    );
    assert_eq!(
        local.current_branch_view_args(),
        ["pr", "view", "--json", pr::PR_FIELDS]
    );
}

#[test]
fn pin_repo_updates_view_and_current_branch_args() {
    let local = GhForge::new(PathBuf::from("."), None);
    local.pin_repo("upstream-org", "widgets");
    assert_eq!(
        local.view_args(7),
        [
            "pr",
            "view",
            "7",
            "--json",
            pr::PR_FIELDS,
            "--repo",
            "upstream-org/widgets"
        ]
    );
    assert_eq!(
        local.current_branch_view_args(),
        [
            "pr",
            "view",
            "--json",
            pr::PR_FIELDS,
            "--repo",
            "upstream-org/widgets"
        ]
    );
}

#[test]
fn list_args_includes_state_limit_fields_and_optional_repo() {
    let without_repo = GhForge::new(PathBuf::from("."), None);
    assert_eq!(
        without_repo.list_args(50),
        vec![
            "pr",
            "list",
            "--state",
            "open",
            "--limit",
            "50",
            "--json",
            pr::PR_LIST_FIELDS,
        ]
    );
    let with_repo = GhForge::new(PathBuf::from("."), Some("octo/widgets".into()));
    assert_eq!(
        with_repo.list_args(20),
        vec![
            "pr",
            "list",
            "--state",
            "open",
            "--limit",
            "20",
            "--json",
            pr::PR_LIST_FIELDS,
            "--repo",
            "octo/widgets",
        ]
    );
}

#[test]
fn open_pull_requests_rejects_zero_limit() {
    let forge = GhForge::new(PathBuf::from("."), None);
    let error = forge.open_pull_requests(0).unwrap_err();
    assert!(
        error.to_string().contains("limit must be at least 1"),
        "{error:#}"
    );
}
