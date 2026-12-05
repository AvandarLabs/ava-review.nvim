use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};

use crate::process::run;

/// The main checkout's root, even when `directory` is inside a linked worktree.
pub fn main_repo_root(directory: &Path) -> Result<PathBuf> {
    let stdout = run(
        "git",
        &["rev-parse", "--path-format=absolute", "--git-common-dir"],
        directory,
    )
    .context("finding the repository (is this a git checkout?)")?;
    let common_directory = PathBuf::from(stdout.trim());
    if common_directory
        .file_name()
        .is_some_and(|name| name == ".git")
    {
        return common_directory
            .parent()
            .map(Path::to_path_buf)
            .context("the git directory has no parent");
    }
    bail!(
        "{} is a bare repository; open the pull request from a checkout",
        common_directory.display()
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{git, repo};

    #[test]
    fn main_repo_root_finds_the_main_checkout_from_a_worktree() {
        let temp_directory = repo();
        let root = temp_directory.path().join("widgets");
        let linked = temp_directory.path().join("linked");
        git(
            &root,
            &[
                "worktree",
                "add",
                "-q",
                "--detach",
                linked.to_str().unwrap(),
            ],
        );
        let found = main_repo_root(&linked).unwrap();
        assert_eq!(found.canonicalize().unwrap(), root.canonicalize().unwrap());
    }

    #[test]
    fn main_repo_root_outside_git_is_an_error() {
        let temp_directory = tempfile::tempdir().unwrap();
        let error = main_repo_root(temp_directory.path()).unwrap_err();
        assert!(format!("{error:#}").contains("git checkout"), "{error:#}");
    }
}
