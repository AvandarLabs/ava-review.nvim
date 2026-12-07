use super::*;
use clap::CommandFactory;

#[test]
fn the_surface_is_well_formed() {
    Cli::command().debug_assert();
}

#[test]
fn a_bare_invocation_has_no_subcommand() {
    let cli = Cli::try_parse_from(["ava-review"]).unwrap();
    assert!(cli.command.is_none());
}

#[test]
fn local_subcommand_accepts_optional_base_repo_and_no_pr() {
    let bare = Cli::try_parse_from(["ava-review", "local"]).unwrap();
    assert_eq!(
        bare.command,
        Some(Command::Local {
            comparison: None,
            base: None,
            repo: None,
            should_skip_pr: false,
        })
    );
    let full = Cli::try_parse_from([
        "ava-review",
        "local",
        "--base",
        "HEAD",
        "--repo",
        "octo/widgets",
        "--no-pr",
    ])
    .unwrap();
    assert_eq!(
        full.command,
        Some(Command::Local {
            comparison: None,
            base: Some("HEAD".into()),
            repo: Some("octo/widgets".into()),
            should_skip_pr: true,
        })
    );
}

#[test]
fn checkout_takes_a_number_and_a_worktree_command() {
    let cli = Cli::try_parse_from([
        "ava-review",
        "checkout",
        "--pr",
        "7",
        "--worktree-cmd",
        "wt pr {n}",
    ])
    .unwrap();
    assert_eq!(
        cli.command,
        Some(Command::Checkout {
            pr: Some(7),
            repo: None,
            worktree_cmd: Some("wt pr {n}".into())
        })
    );
}

#[test]
fn checkout_takes_the_repository_it_expects() {
    let cli = Cli::try_parse_from([
        "ava-review",
        "checkout",
        "--pr",
        "12",
        "--repo",
        "octo/gadgets",
    ])
    .unwrap();
    assert_eq!(
        cli.command,
        Some(Command::Checkout {
            pr: Some(12),
            repo: Some("octo/gadgets".into()),
            worktree_cmd: None
        })
    );
}

#[test]
fn serve_accepts_pr_and_local_mode_flags() {
    let pr_cli =
        Cli::try_parse_from(["ava-review", "serve", "--pr", "7", "--repo", "octo/widgets"])
            .unwrap();
    assert_eq!(
        pr_cli.command,
        Some(Command::Serve {
            comparison: None,
            pr: Some(7),
            is_local: false,
            base: None,
            repo: Some("octo/widgets".into()),
            poll: 60
        })
    );
    let local_cli =
        Cli::try_parse_from(["ava-review", "serve", "--local", "--base", "develop"]).unwrap();
    assert_eq!(
        local_cli.command,
        Some(Command::Serve {
            comparison: None,
            pr: None,
            is_local: true,
            base: Some("develop".into()),
            repo: None,
            poll: 60
        })
    );
}

#[test]
fn serve_rejects_missing_repo_and_conflicting_flags() {
    let invalid_cases: [&[&str]; 3] = [
        &["ava-review", "serve", "--pr", "7"],
        &[
            "ava-review",
            "serve",
            "--pr",
            "7",
            "--local",
            "--repo",
            "o/r",
        ],
        &[
            "ava-review",
            "serve",
            "--pr",
            "7",
            "--repo",
            "o/r",
            "--base",
            "main",
        ],
    ];
    for args in invalid_cases {
        assert!(Cli::try_parse_from(args).is_err(), "{args:?}");
    }
}

#[test]
fn state_path_accepts_local_flag_and_rejects_conflict_with_pr() {
    let local = Cli::try_parse_from(["ava-review", "state-path", "--local"]).unwrap();
    assert_eq!(
        local.command,
        Some(Command::StatePath {
            comparison: None,
            base: None,
            pr: None,
            is_local: true,
            repo: None,
        })
    );
    assert!(Cli::try_parse_from(["ava-review", "state-path", "--pr", "7", "--local"]).is_err());
}

#[test]
fn guide_subcommand_needs_no_arguments() {
    let cli = Cli::try_parse_from(["ava-review", "guide"]).unwrap();
    assert_eq!(cli.command, Some(Command::Guide));
}

#[test]
fn threads_subcommand_captures_pr_repo_and_local_flag() {
    let cli = Cli::try_parse_from([
        "ava-review",
        "threads",
        "--pr",
        "7",
        "--repo",
        "octo/widgets",
        "--local",
    ])
    .unwrap();
    assert_eq!(
        cli.command,
        Some(Command::Threads {
            comparison: None,
            pr: Some(7),
            repo: Some("octo/widgets".into()),
            socket: None,
            is_local_only: true,
        })
    );
}

#[test]
fn reply_subcommand_captures_positional_thread_id_and_body() {
    let cli =
        Cli::try_parse_from(["ava-review", "reply", "loc-1", "--body", "Done. (abc1234)"]).unwrap();
    assert_eq!(
        cli.command,
        Some(Command::Reply {
            comparison: None,
            thread_id: Some("loc-1".into()),
            body: Some("Done. (abc1234)".into()),
            pr: None,
            repo: None,
            socket: None,
        })
    );
}

#[test]
fn prepass_write_subcommand_captures_input_file_flag() {
    let cli =
        Cli::try_parse_from(["ava-review", "prepass-write", "--input", "findings.json"]).unwrap();
    assert_eq!(
        cli.command,
        Some(Command::PrepassWrite {
            comparison: None,
            input: Some(std::path::PathBuf::from("findings.json")),
            pr: None,
            repo: None,
            socket: None,
        })
    );
}

#[test]
fn prs_uses_default_limit_and_optional_repo() {
    let bare = Cli::try_parse_from(["ava-review", "prs"]).unwrap();
    assert_eq!(
        bare.command,
        Some(Command::Prs {
            repo: None,
            limit: 50,
        })
    );
    let filtered = Cli::try_parse_from([
        "ava-review",
        "prs",
        "--repo",
        "octo/widgets",
        "--limit",
        "15",
    ])
    .unwrap();
    assert_eq!(
        filtered.command,
        Some(Command::Prs {
            repo: Some("octo/widgets".into()),
            limit: 15,
        })
    );
    assert!(Cli::try_parse_from(["ava-review", "prs", "--limit", "0"]).is_err());
}

#[test]
fn owners_subcommand_needs_no_arguments() {
    let owners = Cli::try_parse_from(["ava-review", "owners"]).unwrap();
    assert_eq!(owners.command, Some(Command::Owners));
}

#[test]
fn repos_applies_default_limit_accepts_owner_and_rejects_zero_limit() {
    let default_repos = Cli::try_parse_from(["ava-review", "repos"]).unwrap();
    assert_eq!(
        default_repos.command,
        Some(Command::Repos {
            owner: None,
            limit: 100,
        })
    );
    let org_repos =
        Cli::try_parse_from(["ava-review", "repos", "--owner", "acme", "--limit", "25"]).unwrap();
    assert_eq!(
        org_repos.command,
        Some(Command::Repos {
            owner: Some("acme".into()),
            limit: 25,
        })
    );
    assert!(Cli::try_parse_from(["ava-review", "repos", "--limit", "0"]).is_err());
}

#[test]
fn comparison_and_base_together_are_a_usage_error() {
    assert!(Cli::try_parse_from(["ava-review", "state-path", "--comparison", "."]).is_ok());
    assert!(Cli::try_parse_from(["ava-review", "state-path", "--base", "main"]).is_ok());
    let error = Cli::try_parse_from([
        "ava-review",
        "state-path",
        "--comparison",
        ".",
        "--base",
        "main",
    ])
    .unwrap_err();
    assert_eq!(error.kind(), clap::error::ErrorKind::ArgumentConflict);
}

#[test]
fn a_reply_comparison_conflicts_with_explicit_pr_selection() {
    for (option, value) in [("--comparison", "."), ("--pr", "7")] {
        assert!(
            Cli::try_parse_from(["ava-review", "reply", "loc-1", "--body", "x", option, value])
                .is_ok()
        );
    }
    let error = Cli::try_parse_from([
        "ava-review",
        "reply",
        "loc-1",
        "--body",
        "x",
        "--comparison",
        ".",
        "--pr",
        "7",
    ])
    .unwrap_err();
    assert_eq!(error.kind(), clap::error::ErrorKind::ArgumentConflict);
}
