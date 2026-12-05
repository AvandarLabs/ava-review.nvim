//! Where a pull request's review state lives on disk.

use std::path::{Path, PathBuf};

use anyhow::{Result, bail};

/// Where a pull request's review state lives:
/// `<state home>/<app>/<owner>/<repo>/pr-<number>`. The state home is
/// `$XDG_STATE_HOME` when it is absolute (the XDG rule), else `~/.local/state`.
///
/// Fails when `owner` or `repo` could not be one directory name, so neither
/// can climb out of the state home.
pub fn state_dir(
    xdg_state_home: Option<&Path>,
    home: &Path,
    app: &str,
    owner: &str,
    repo: &str,
    number: u64,
) -> Result<PathBuf> {
    check_component("owner", owner)?;
    check_component("repository name", repo)?;
    let base = build_state_base_directory(xdg_state_home, home).join(app);
    Ok(base.join(owner).join(repo).join(format!("pr-{number}")))
}

/// Where an unlinked local worktree review's state lives on disk.
///
/// Uses `<state home>/<app>/<owner>/<repo>/local-<branch_slug>-<hash8>` when
/// `owner_repo` is known, or
/// `<state home>/<app>/_local/<dir_slug>-<root_hash8>/local-<branch_slug>-<hash8>`
/// when no remote repository name is available.
pub fn local_state_dir(
    xdg_state_home: Option<&Path>,
    home: &Path,
    app: &str,
    owner_repo: Option<(&str, &str)>,
    worktree_root: &Path,
    branch: &str,
) -> Result<PathBuf> {
    let base = build_state_base_directory(xdg_state_home, home).join(app);
    let repo_directory = if let Some((owner, repo)) = owner_repo {
        check_component("owner", owner)?;
        check_component("repository name", repo)?;
        base.join(owner).join(repo)
    } else {
        let root_name = worktree_root
            .file_name()
            .and_then(|name| name.to_str())
            .unwrap_or("repo");
        let directory_slug = sanitize_slug(root_name, 32, "repo");
        let root_hash = fnv1a_hash32(worktree_root.as_os_str().as_encoded_bytes());
        base.join("_local")
            .join(format!("{directory_slug}-{root_hash:08x}"))
    };
    let branch_slug = sanitize_slug(branch, 40, "branch");
    let mut hash_input = worktree_root.as_os_str().as_encoded_bytes().to_vec();
    hash_input.push(0);
    hash_input.extend_from_slice(branch.as_bytes());
    let branch_hash = fnv1a_hash32(&hash_input);
    Ok(repo_directory.join(format!("local-{branch_slug}-{branch_hash:08x}")))
}

fn build_state_base_directory(xdg_state_home: Option<&Path>, home: &Path) -> PathBuf {
    xdg_state_home
        .filter(|path| path.is_absolute())
        .map_or_else(|| home.join(".local").join("state"), Path::to_path_buf)
}

fn sanitize_slug(raw: &str, max_len: usize, fallback: &str) -> String {
    let mut slug = String::new();
    let mut was_previous_dash = false;
    for character in raw.chars() {
        if character.is_ascii_alphanumeric() || matches!(character, '.' | '_' | '-') {
            slug.push(character);
            was_previous_dash = false;
        } else if !was_previous_dash {
            slug.push('-');
            was_previous_dash = true;
        }
        if slug.len() >= max_len {
            break;
        }
    }
    let trimmed = slug.trim_matches(['-', '.']);
    if trimmed.is_empty() {
        fallback.to_owned()
    } else {
        trimmed.to_owned()
    }
}

/// Computes the 32-bit FNV-1a digest of `bytes` for short deterministic path
/// suffixes such as collision-free state directory and daemon socket names.
#[must_use]
pub fn fnv1a_hash32(bytes: &[u8]) -> u32 {
    let mut hash = 0x811c_9dc5_u32;
    for &byte in bytes {
        hash ^= u32::from(byte);
        hash = hash.wrapping_mul(0x0100_0193_u32);
    }
    hash
}

/// Refuses a value that `Path::join` would not treat as one plain directory:
/// empty, `.`, `..`, or anything holding a path separator (an absolute value
/// would even replace the base).
fn check_component(label: &str, value: &str) -> Result<()> {
    let is_one_plain_name = !matches!(value, "" | "." | "..") && !value.contains(['/', '\\']);
    if !is_one_plain_name {
        bail!("the {label} {value:?} is not a plain name, so it cannot name a state directory");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn widgets_directory(xdg_state_home: Option<&Path>) -> PathBuf {
        state_dir(
            xdg_state_home,
            Path::new("/home/u"),
            "ava-review",
            "octo",
            "widgets",
            7,
        )
        .unwrap()
    }

    fn build_test_local_state_directory(
        owner_repo: Option<(&str, &str)>,
        worktree_root: &str,
        branch: &str,
    ) -> PathBuf {
        local_state_dir(
            Some(Path::new("/x/state")),
            Path::new("/home/u"),
            "ava-review",
            owner_repo,
            Path::new(worktree_root),
            branch,
        )
        .unwrap()
    }

    fn error_for(owner: &str, repo: &str) -> String {
        let error =
            state_dir(None, Path::new("/home/u"), "ava-review", owner, repo, 7).unwrap_err();
        format!("{error:#}")
    }

    #[test]
    fn state_dir_prefers_an_absolute_xdg_state_home() {
        assert_eq!(
            widgets_directory(Some(Path::new("/x/state"))),
            PathBuf::from("/x/state/ava-review/octo/widgets/pr-7")
        );
    }

    #[test]
    fn state_dir_ignores_a_relative_xdg_state_home() {
        assert_eq!(
            widgets_directory(Some(Path::new("rel"))),
            PathBuf::from("/home/u/.local/state/ava-review/octo/widgets/pr-7")
        );
    }

    #[test]
    fn state_dir_defaults_under_home() {
        assert_eq!(
            widgets_directory(None),
            PathBuf::from("/home/u/.local/state/ava-review/octo/widgets/pr-7")
        );
    }

    #[test]
    fn state_dir_rejects_components_that_escape_or_vanish() {
        for owner in ["", ".", "..", "a/b", "/etc", "a\\b"] {
            assert!(error_for(owner, "widgets").contains("owner"), "{owner:?}");
        }
        for repo in ["", ".", "..", "x/..", "/etc"] {
            assert!(
                error_for("octo", repo).contains("repository name"),
                "{repo:?}"
            );
        }
    }

    #[test]
    fn state_dir_names_the_rejected_component() {
        assert!(
            error_for("..", "widgets").contains("\"..\""),
            "{}",
            error_for("..", "widgets")
        );
    }

    #[test]
    fn state_dir_accepts_dotted_names() {
        assert!(
            state_dir(
                None,
                Path::new("/h"),
                "ava-review",
                "octo.org",
                ".github",
                1
            )
            .is_ok()
        );
    }

    #[test]
    fn local_state_dir_separates_case_and_worktree_collisions() {
        let with_repo = build_test_local_state_directory(
            Some(("octo", "widgets")),
            "/work/widgets",
            "feat/auth",
        );
        let with_repo_text = with_repo.to_string_lossy();
        assert!(
            with_repo_text.starts_with("/x/state/ava-review/octo/widgets/local-feat-auth-"),
            "{with_repo_text}"
        );

        let different_case = build_test_local_state_directory(
            Some(("octo", "widgets")),
            "/work/widgets",
            "feat/Auth",
        );
        assert_ne!(with_repo, different_case);

        let different_worktree = build_test_local_state_directory(
            Some(("octo", "widgets")),
            "/work/widgets-2",
            "feat/auth",
        );
        assert_ne!(with_repo, different_worktree);
    }

    #[test]
    fn local_state_dir_uses_local_namespace_and_fallback_branch_slug_without_remote() {
        let without_repo = build_test_local_state_directory(None, "/work/my repo", "///");
        let without_repo_text = without_repo.to_string_lossy();
        assert!(
            without_repo_text.contains("/_local/my-repo-")
                && without_repo_text.contains("/local-branch-"),
            "{without_repo_text}"
        );
    }

    #[test]
    fn local_state_dir_rejects_escaping_owner_or_repo_components() {
        assert!(
            local_state_dir(
                None,
                Path::new("/h"),
                "ava-review",
                Some(("..", "widgets")),
                Path::new("/w"),
                "main",
            )
            .is_err()
        );
    }
}
