use super::*;

#[test]
fn parse_pr_number_accepts_plain_and_trimmed_hash_prefixed_digits() {
    assert_eq!(parse_pr_number("12").unwrap(), 12);
    assert_eq!(parse_pr_number(" #34\n").unwrap(), 34);
}

#[test]
fn parse_pr_number_rejects_non_numeric_input() {
    assert!(parse_pr_number("abc").is_err());
}

#[test]
fn parse_repo_returns_owner_and_name_for_valid_slug() {
    assert_eq!(
        parse_repo("octo/widgets").unwrap(),
        ("octo".to_owned(), "widgets".to_owned())
    );
}

#[test]
fn parse_repo_rejects_missing_empty_or_extra_slash_segments() {
    assert!(parse_repo("widgets").is_err());
    assert!(parse_repo("/widgets").is_err());
    assert!(parse_repo("a/b/c").is_err());
}

#[test]
fn run_fails_when_no_subcommand_is_present() {
    let cli = Cli { command: None };
    let error = run(&cli, Theme::dark(false)).expect_err("bare Cli should fail in commands::run");
    assert!(error.to_string().contains("no subcommand specified"));
}

#[test]
fn exit_code_for_error_returns_three_only_for_auth_errors() {
    let auth_error =
        anyhow::Error::new(review_core::ForgeAuthError::new("gh auth login")).context("prs");
    assert_eq!(exit_code_for_error(&auth_error), 3);
    assert_eq!(exit_code_for_error(&anyhow::anyhow!("network down")), 1);
}
