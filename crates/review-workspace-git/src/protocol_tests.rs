use review_core::ports::{DiskHash, Workspace};
use review_protocol::{
    addressing::{ScopeKind, build_repo_key},
    content_hash::ContentHash,
};

use super::{GitWorkspace, probe_branch_input, probe_review_address};
use crate::{
    process::run_bytes_unlocked,
    test_support::{git, repo},
};

#[test]
fn detects_unborn_detached_and_ambiguous_branches() {
    let temp = repo();
    let workspace = temp.path().join("widgets");
    git(&workspace, &["branch", "feature"]);
    git(&workspace, &["tag", "feature"]);
    git(&workspace, &["symbolic-ref", "HEAD", "refs/heads/feature"]);
    assert_eq!(probe_branch_input(&workspace).unwrap(), "heads/feature");
    git(&workspace, &["checkout", "--detach"]);
    let short =
        run_bytes_unlocked("git", &["rev-parse", "--short=12", "HEAD"], &workspace).unwrap();
    assert_eq!(
        probe_branch_input(&workspace).unwrap(),
        format!("detached-{}", std::str::from_utf8(&short).unwrap().trim())
    );
    let unborn = tempfile::tempdir().unwrap();
    git(unborn.path(), &["init", "-b", "main"]);
    assert_eq!(probe_branch_input(unborn.path()).unwrap(), "main");
}

#[test]
fn linked_worktrees_use_the_canonical_common_dir_and_share_the_repo_key() {
    let temp = repo();
    let workspace = temp.path().join("widgets");
    let linked = temp.path().join("linked");
    git(
        &workspace,
        &["worktree", "add", "-b", "other", linked.to_str().unwrap()],
    );
    let main_inputs = probe_review_address(&workspace).unwrap();
    let linked_inputs = probe_review_address(&linked).unwrap();
    assert_eq!(
        main_inputs.common_git_dir,
        workspace.join(".git").canonicalize().unwrap()
    );
    assert_eq!(main_inputs.common_git_dir, linked_inputs.common_git_dir);
    assert_eq!(
        build_repo_key(None, &main_inputs.common_git_dir).unwrap(),
        build_repo_key(None, &linked_inputs.common_git_dir).unwrap()
    );
    assert_ne!(main_inputs.repo_root, linked_inputs.repo_root);
    assert_eq!(main_inputs.branch, "main");
    assert_eq!(linked_inputs.branch, "other");
    assert!(
        build_repo_key(None, &linked_inputs.common_git_dir)
            .unwrap()
            .starts_with("_local/widgets-")
    );
}

#[test]
fn a_bare_repository_uses_its_own_basename() {
    let temp = repo();
    let source = temp.path().join("widgets");
    let bare = temp.path().join("widgets.git");
    git(
        temp.path(),
        &[
            "clone",
            "--bare",
            source.to_str().unwrap(),
            bare.to_str().unwrap(),
        ],
    );
    let linked = temp.path().join("linked");
    git(&bare, &["worktree", "add", linked.to_str().unwrap()]);
    let probe = probe_review_address(&linked).unwrap();
    assert!(
        build_repo_key(None, &probe.common_git_dir)
            .unwrap()
            .starts_with("_local/widgets-git-")
    );
}

#[test]
fn the_working_index_and_head_scopes_find_different_changes() {
    let temp = repo();
    let workspace = temp.path().join("widgets");
    std::fs::write(workspace.join("a.txt"), b"changed\n").unwrap();
    std::fs::write(workspace.join("new.txt"), b"new\n").unwrap();
    std::fs::write(workspace.join("staged.txt"), b"staged version\n").unwrap();
    git(&workspace, &["add", "staged.txt"]);
    let workspace = GitWorkspace::new(workspace);
    assert_eq!(
        workspace
            .list_changed_files_in_scope(ScopeKind::Dot)
            .unwrap(),
        ["a.txt", "new.txt", "staged.txt"]
    );
    assert_eq!(
        workspace
            .list_changed_files_in_scope(ScopeKind::Working)
            .unwrap(),
        ["a.txt", "new.txt"]
    );
    assert_eq!(
        workspace
            .list_changed_files_in_scope(ScopeKind::Staged)
            .unwrap(),
        ["staged.txt"]
    );
    assert_eq!(
        workspace.file_in_index("staged.txt").unwrap().as_deref(),
        Some(b"staged version\n".as_slice())
    );
}

#[test]
fn content_hashes_match_raw_disk_and_treat_dangling_links_as_deleted() {
    let temp = repo();
    let root = temp.path().join("widgets");
    std::fs::write(root.join("a.txt"), b"hello\n").unwrap();
    std::fs::create_dir_all(root.join("x/y")).unwrap();
    std::os::unix::fs::symlink(".//x/./y/", root.join("link")).unwrap();
    std::os::unix::fs::symlink("missing", root.join("dangling")).unwrap();
    let workspace = GitWorkspace::new(root);
    assert!(
        matches!(workspace.disk_content_hash("a.txt").unwrap(), DiskHash::Hash(ContentHash::Sha256(hex)) if hex == "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03")
    );
    assert!(matches!(
        workspace.disk_content_hash("dangling").unwrap(),
        DiskHash::Hash(ContentHash::Deleted)
    ));
    assert!(matches!(
        workspace.disk_content_hash("missing").unwrap(),
        DiskHash::Hash(ContentHash::Deleted)
    ));
    assert!(
        matches!(workspace.disk_content_hash("link").unwrap(), DiskHash::Hash(ContentHash::Sha256(hex)) if hex == "bd3c9047d6816c3172f52ddb42bf77c72ca025e4d22acbff3e9bbd4ab5b9048b")
    );
    assert!(matches!(
        workspace.disk_content_hash("x").unwrap(),
        DiskHash::Unhashable(_)
    ));
}

#[test]
fn directory_symlinks_outside_the_worktree_are_not_hashed() {
    let temp = repo();
    let root = temp.path().join("widgets");
    std::fs::write(temp.path().join("external"), b"external bytes").unwrap();
    std::os::unix::fs::symlink(temp.path(), root.join("outside")).unwrap();
    let workspace = GitWorkspace::new(root);
    assert!(
        matches!(workspace.disk_content_hash("outside/external").unwrap(), DiskHash::Unhashable(reason) if reason.contains("outside"))
    );
}
