//! A pull request's worktree: checking it out, and reading its files and
//! history. Generic: it knows git and gh, and nothing about any editor.

mod address;
mod base_fetch;
mod cache;
mod checkout;
mod content_hash;
mod custom;
mod default_checkout;
mod fast_forward;
mod git_output;
mod local_ref;
mod process;
mod push;
mod remote_url;
mod repo;
mod scope_files;
mod status;
#[cfg(test)]
mod test_support;
mod unattended;
mod workspace;
mod worktree_path;
mod worktree_reuse;

pub use address::{probe_branch_input, probe_review_address};
pub use cache::{ensure_managed_clone, managed_repo_directory};
pub use checkout::{WorktreeCommand, checkout_pr, render_custom};
pub use custom::last_path_line;
pub use default_checkout::default_worktree_path;
pub use local_ref::{
    BranchProbe, LocalWorktreeInfo, default_comparison, find_default_base_branch,
    inspect_local_worktree, read_current_branch, validate_git_ref,
};
pub use remote_url::{infer_origin_repo, parse_owner_repo_from_remote_url};
pub use repo::main_repo_root;
pub use workspace::{FETCH_TIMEOUT, GitWorkspace};
pub use worktree_reuse::{
    WorktreeEntry, find_existing_pr_worktree, parse_worktree_list_porcelain,
    select_reusable_worktree,
};

#[cfg(test)]
mod cache_tests {
    use std::fs;
    use std::path::{Path, PathBuf};

    use crate::cache::ensure_managed_clone_with;
    use crate::managed_repo_directory;
    use crate::test_support::{git, repo};

    #[test]
    fn managed_repo_directory_uses_absolute_xdg_or_home_cache_and_rejects_unsafe_segments() {
        let home = Path::new("/Users/octo");
        assert_eq!(
            managed_repo_directory(
                Some(Path::new("/var/cache")),
                home,
                "ava-review",
                "acme",
                "widgets"
            )
            .unwrap(),
            PathBuf::from("/var/cache/ava-review/repos/acme/widgets")
        );
        assert_eq!(
            managed_repo_directory(None, home, "ava-review", "acme", "widgets").unwrap(),
            PathBuf::from("/Users/octo/.cache/ava-review/repos/acme/widgets")
        );
        assert_eq!(
            managed_repo_directory(
                Some(Path::new("relative")),
                home,
                "ava-review",
                "acme",
                "widgets"
            )
            .unwrap(),
            PathBuf::from("/Users/octo/.cache/ava-review/repos/acme/widgets")
        );
        for bad in ["", ".", "..", "-flag", "a/b", "a\\b", "has space"] {
            assert!(managed_repo_directory(None, home, "ava-review", bad, "widgets").is_err());
            assert!(managed_repo_directory(None, home, "ava-review", "acme", bad).is_err());
        }
    }

    #[test]
    fn ensure_managed_clone_reuses_matching_repo_and_refuses_unrelated_dirs() {
        let temp_directory = repo();
        let root = temp_directory.path().join("widgets");
        git(
            &root,
            &[
                "remote",
                "add",
                "origin",
                "https://github.com/Acme/Widgets.git",
            ],
        );
        let reused = ensure_managed_clone_with(&root, "acme", "widgets", |_, _| {
            panic!("should reuse existing clone without cloning")
        })
        .unwrap();
        assert_eq!(reused.canonicalize().unwrap(), root.canonicalize().unwrap());

        let wrong = ensure_managed_clone_with(&root, "other", "widgets", |_, _| {
            panic!("should refuse wrong remote without cloning")
        })
        .unwrap_err();
        assert!(format!("{wrong:#}").contains("other/widgets"));
        assert!(
            root.join("a.txt").exists(),
            "must not delete wrong-remote repo"
        );

        let stray = temp_directory.path().join("stray");
        fs::create_dir_all(&stray).unwrap();
        fs::write(stray.join("keep.txt"), "mine").unwrap();
        let stray_error = ensure_managed_clone_with(&stray, "acme", "widgets", |_, _| {
            panic!("should refuse non-git directory")
        })
        .unwrap_err();
        assert!(format!("{stray_error:#}").contains(&stray.display().to_string()));
        assert!(stray.join("keep.txt").exists(), "must not delete stray dir");
    }

    #[test]
    fn ensure_managed_clone_removes_staging_directory_when_clone_fails() {
        let temp_directory = tempfile::tempdir().unwrap();
        let target = temp_directory
            .path()
            .join("repos")
            .join("acme")
            .join("widgets");
        let error = ensure_managed_clone_with(&target, "acme", "widgets", |_slug, destination| {
            fs::create_dir_all(destination)?;
            fs::write(destination.join("partial"), "junk")?;
            anyhow::bail!("simulated clone failure")
        })
        .unwrap_err();
        assert!(format!("{error:#}").contains("simulated clone failure"));
        assert!(
            !target.exists(),
            "partial clone dir must not be published on failure"
        );
        let remaining_entries: Vec<_> = fs::read_dir(target.parent().unwrap()).unwrap().collect();
        assert!(
            remaining_entries.is_empty(),
            "staging clone dir must be removed on failure"
        );
    }

    #[cfg(unix)]
    #[test]
    fn ensure_managed_clone_refuses_broken_symlink() {
        let temp_directory = tempfile::tempdir().unwrap();
        let parent = temp_directory.path().join("repos").join("acme");
        fs::create_dir_all(&parent).unwrap();
        let broken_link = parent.join("broken");
        std::os::unix::fs::symlink(
            temp_directory.path().join("nonexistent-target"),
            &broken_link,
        )
        .unwrap();
        let symlink_error = ensure_managed_clone_with(&broken_link, "acme", "broken", |_, _| {
            panic!("must refuse broken symlink instead of cloning")
        })
        .unwrap_err();
        assert!(format!("{symlink_error:#}").contains("broken"));
    }
}

#[cfg(test)]
mod protocol_tests;
