//! Hook failure, stash isolation, gitignore, submodule, and linked-worktree
//! edge-case tests for `Workspace::fast_forward_to`.

use std::fs;
use std::path::Path;

use review_core::ports::{FastForwardOutcome, Workspace};

use super::*;
use crate::GitWorkspace;
use crate::process::run;
use crate::status::read_head_commit;
use crate::test_support::git;

#[cfg(unix)]
fn write_executable_hook(worktree_directory: &Path, hook_name: &str, script: &str) {
    use std::os::unix::fs::PermissionsExt;

    let hooks_directory = worktree_directory.join(".git/hooks");
    fs::create_dir_all(&hooks_directory).unwrap();
    let hook_path = hooks_directory.join(hook_name);
    fs::write(&hook_path, script).unwrap();
    fs::set_permissions(&hook_path, fs::Permissions::from_mode(0o755)).unwrap();
}

#[cfg(unix)]
#[test]
fn non_conflict_stash_pop_failure_returns_error_naming_head_and_stash() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let _initial_sha = commit_file(&worktree_directory, "tracked.txt", "before\n");
    git(&worktree_directory, &["push", "-q", "origin", "main"]);
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "a.txt", "upstream\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);
    fs::write(worktree_directory.join("tracked.txt"), "local dirty\n").unwrap();
    write_executable_hook(
        &worktree_directory,
        "post-merge",
        "#!/bin/sh\n: > \"$(git rev-parse --git-dir)/index.lock\"\n",
    );

    let error = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap_err();

    let stash_sha = read_stash_sha(&worktree_directory);
    let message = format!("{error:#}");
    assert_eq!(read_head_commit(&worktree_directory).unwrap(), target_sha);
    assert!(message.contains("git stash apply failed"), "{message}");
    assert!(message.contains("HEAD"), "{message}");
    assert!(message.contains(&target_sha), "{message}");
    assert!(message.contains("stash"), "{message}");
    assert!(message.contains(&stash_sha), "{message}");
}

#[cfg(unix)]
#[test]
fn concurrent_shared_stash_push_applies_pinned_stash_without_dropping_other_stash() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let initial_sha = commit_file(&worktree_directory, "tracked.txt", "before\n");
    git(&worktree_directory, &["push", "-q", "origin", "main"]);
    let linked_directory = create_detached_worktree(&worktree_directory, "linked");
    fs::write(linked_directory.join("other.txt"), "other worktree stash\n").unwrap();
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "a.txt", "upstream\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);
    fs::write(worktree_directory.join("tracked.txt"), "local dirty\n").unwrap();
    let hook_script = format!(
        "#!/bin/sh\ngit -C '{}' -c user.name=other -c user.email=other@localhost stash push -u -q -m other-worktree\n",
        linked_directory.display()
    );
    write_executable_hook(&worktree_directory, "post-merge", &hook_script);

    let outcome = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap();

    assert_eq!(
        outcome,
        FastForwardOutcome::FastForwarded {
            previous_sha: initial_sha,
            head_sha: target_sha,
        }
    );
    assert_file_text(&worktree_directory, "tracked.txt", "local dirty\n");
    assert!(!worktree_directory.join("other.txt").exists());
    let top_subject = run(
        "git",
        &["show", "-s", "--format=%s", "refs/stash"],
        &worktree_directory,
    )
    .unwrap();
    assert!(top_subject.contains("other-worktree"), "{top_subject}");
}

#[cfg(unix)]
#[test]
fn surfaces_rollback_error_when_fast_forward_and_stash_rollback_both_fail() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let initial_sha = commit_file(&worktree_directory, "tracked.txt", "before\n");
    git(&worktree_directory, &["push", "-q", "origin", "main"]);
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "a.txt", "upstream\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);
    fs::write(worktree_directory.join("tracked.txt"), "local dirty\n").unwrap();
    let hook_script = format!(
        "#!/bin/sh\nif [ \"$1\" = \"prepared\" ] && grep -q '{target_sha} refs/heads/main'; then\n  : > \"$(git rev-parse --git-dir)/index.lock\"\n  exit 1\nfi\n"
    );
    write_executable_hook(&worktree_directory, "reference-transaction", &hook_script);

    let error = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap_err();

    let stash_sha = read_stash_sha(&worktree_directory);
    let message = format!("{error:#}");
    assert_eq!(read_head_commit(&worktree_directory).unwrap(), initial_sha);
    assert!(message.contains("rolling back auto-stash"), "{message}");
    assert!(message.contains(&stash_sha), "{message}");
}

#[test]
fn refuses_fast_forward_when_rebase_is_in_progress_on_detached_head() {
    let (_temp_directory, worktree_directory, _origin_directory) = create_origin_and_worktree();
    let ancestor_sha = commit_file(&worktree_directory, "step1.txt", "one\n");
    let target_sha = commit_file(&worktree_directory, "step2.txt", "two\n");
    git(&worktree_directory, &["push", "-q", "origin", "main"]);
    git(
        &worktree_directory,
        &["checkout", "-q", "--detach", &ancestor_sha],
    );
    fs::create_dir_all(worktree_directory.join(".git/rebase-merge")).unwrap();

    let error = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap_err();

    let message = format!("{error:#}");
    assert!(message.contains("rebase-merge"), "{message}");
    assert_eq!(read_head_commit(&worktree_directory).unwrap(), ancestor_sha);
}

#[test]
fn preserves_preexisting_user_stash_entry_across_auto_stash_and_restore() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let initial_sha = read_head_commit(&worktree_directory).unwrap();
    fs::write(worktree_directory.join("saved.txt"), "older stash\n").unwrap();
    git(
        &worktree_directory,
        &["stash", "push", "--include-untracked", "-q"],
    );
    let preexisting_stash_sha = read_stash_sha(&worktree_directory);
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "a.txt", "upstream\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);
    fs::write(worktree_directory.join("draft.txt"), "active draft\n").unwrap();

    let outcome = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap();

    assert_eq!(
        outcome,
        FastForwardOutcome::FastForwarded {
            previous_sha: initial_sha,
            head_sha: target_sha,
        }
    );
    assert_file_text(&worktree_directory, "draft.txt", "active draft\n");
    assert_eq!(read_stash_sha(&worktree_directory), preexisting_stash_sha);
}

#[test]
fn parent_file_collision_with_nested_untracked_stash_reports_only_nested_path() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let initial_sha = read_head_commit(&worktree_directory).unwrap();
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "nested", "upstream regular file\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);
    fs::create_dir_all(worktree_directory.join("nested")).unwrap();
    fs::write(
        worktree_directory.join("nested/child.txt"),
        "local nested\n",
    )
    .unwrap();
    fs::write(worktree_directory.join("scratch.txt"), "safe note\n").unwrap();

    let outcome = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap();

    assert_eq!(
        outcome,
        FastForwardOutcome::RestoreConflict {
            previous_sha: initial_sha,
            head_sha: target_sha,
            conflicted_paths: vec!["nested/child.txt".to_owned()],
        }
    );
    assert!(has_stash_ref(&worktree_directory));
}

#[test]
fn protects_gitignored_file_in_clean_and_dirty_worktrees_and_rolls_back_stash() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let _ignore_sha = commit_file(&worktree_directory, ".gitignore", "local.env\n");
    let initial_sha = commit_file(&worktree_directory, "tracked.txt", "clean\n");
    git(&worktree_directory, &["push", "-q", "origin", "main"]);
    fs::write(worktree_directory.join("local.env"), "SECRET=keep_me\n").unwrap();
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    fs::write(peer_directory.join(".gitignore"), "").unwrap();
    let target_sha = commit_file(&peer_directory, "local.env", "SECRET=from_pr\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);

    assert!(
        GitWorkspace::new(worktree_directory.clone())
            .fast_forward_to(&target_sha)
            .is_err()
    );
    assert_eq!(read_head_commit(&worktree_directory).unwrap(), initial_sha);
    assert_file_text(&worktree_directory, "local.env", "SECRET=keep_me\n");

    fs::write(worktree_directory.join("saved.txt"), "user stash\n").unwrap();
    git(
        &worktree_directory,
        &["stash", "push", "--include-untracked", "-q"],
    );
    let preexisting_stash_sha = read_stash_sha(&worktree_directory);
    fs::write(worktree_directory.join("tracked.txt"), "dirty tracked\n").unwrap();
    fs::write(worktree_directory.join("notes.txt"), "dirty untracked\n").unwrap();

    assert!(
        GitWorkspace::new(worktree_directory.clone())
            .fast_forward_to(&target_sha)
            .is_err()
    );
    assert_eq!(read_head_commit(&worktree_directory).unwrap(), initial_sha);
    assert_file_text(&worktree_directory, "local.env", "SECRET=keep_me\n");
    assert_file_text(&worktree_directory, "tracked.txt", "dirty tracked\n");
    assert_file_text(&worktree_directory, "notes.txt", "dirty untracked\n");
    assert_eq!(read_stash_sha(&worktree_directory), preexisting_stash_sha);
}

fn attach_local_submodule(temp_root: &Path, worktree_directory: &Path) {
    let submodule_source_directory = temp_root.join("sub-source");
    fs::create_dir_all(&submodule_source_directory).unwrap();
    git(&submodule_source_directory, &["init", "-q", "-b", "main"]);
    commit_file(&submodule_source_directory, "sub.txt", "v1\n");
    git(
        worktree_directory,
        &[
            "-c",
            "protocol.file.allow=always",
            "submodule",
            "-q",
            "add",
            submodule_source_directory.to_str().unwrap(),
            "sub",
        ],
    );
    git(worktree_directory, &["commit", "-q", "-m", "add submodule"]);
    git(worktree_directory, &["push", "-q", "origin", "main"]);
}

#[test]
fn dirty_submodule_with_preexisting_stash_fast_forwards_without_popping_user_stash() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    attach_local_submodule(temp_directory.path(), &worktree_directory);
    let initial_sha = read_head_commit(&worktree_directory).unwrap();
    fs::write(worktree_directory.join("saved.txt"), "user stash\n").unwrap();
    git(
        &worktree_directory,
        &["stash", "push", "--include-untracked", "-q"],
    );
    let preexisting_stash_sha = read_stash_sha(&worktree_directory);
    fs::write(worktree_directory.join("sub/sub.txt"), "dirty submodule\n").unwrap();
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "a.txt", "upstream\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);

    let outcome = GitWorkspace::new(worktree_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap();

    assert_eq!(
        outcome,
        FastForwardOutcome::FastForwarded {
            previous_sha: initial_sha,
            head_sha: target_sha,
        }
    );
    assert!(!worktree_directory.join("saved.txt").exists());
    assert_file_text(&worktree_directory, "sub/sub.txt", "dirty submodule\n");
    assert_eq!(read_stash_sha(&worktree_directory), preexisting_stash_sha);
}

#[test]
fn linked_worktree_with_trailing_space_and_bisect_or_sequencer_refuses_fast_forward() {
    let (temp_directory, worktree_directory, origin_directory) = create_origin_and_worktree();
    let initial_sha = read_head_commit(&worktree_directory).unwrap();
    let linked_directory = create_detached_worktree(&worktree_directory, "linked worktree ");
    let peer_directory = create_peer_clone(temp_directory.path(), &origin_directory);
    let target_sha = commit_file(&peer_directory, "a.txt", "upstream\n");
    git(&peer_directory, &["push", "-q", "origin", "main"]);
    let bisect_path = read_git_state_path(&linked_directory, "BISECT_LOG");
    fs::write(&bisect_path, "git bisect start\n").unwrap();

    let bisect_error = GitWorkspace::new(linked_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap_err();
    assert!(format!("{bisect_error:#}").contains("BISECT_LOG"));
    assert_eq!(read_head_commit(&linked_directory).unwrap(), initial_sha);

    fs::remove_file(&bisect_path).unwrap();
    let sequencer_path = read_git_state_path(&linked_directory, "sequencer");
    fs::create_dir_all(&sequencer_path).unwrap();

    let sequencer_error = GitWorkspace::new(linked_directory.clone())
        .fast_forward_to(&target_sha)
        .unwrap_err();
    assert!(format!("{sequencer_error:#}").contains("sequencer"));
    assert_eq!(read_head_commit(&linked_directory).unwrap(), initial_sha);
}
