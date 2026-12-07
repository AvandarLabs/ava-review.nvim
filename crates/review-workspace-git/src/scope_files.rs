//! Enumerate exact comparison scopes without refreshing the index on disk.

use std::collections::BTreeSet;
use std::path::Path;

use anyhow::{Context, Result, bail};
use review_protocol::{addressing::ScopeKind, paths::is_safe_repo_path};

use crate::{git_output::parse_nul_paths, process::run_bytes_unlocked};

pub fn list_changed_files(root: &Path, scope: ScopeKind) -> Result<Vec<String>> {
    let diff = match scope {
        ScopeKind::Dot => &["diff", "--name-only", "-z", "HEAD", "--"][..],
        ScopeKind::Working => &["diff", "--name-only", "-z", "--"],
        ScopeKind::Staged => &["diff", "--name-only", "-z", "--staged", "--"],
        ScopeKind::BaseRef => bail!("a base-ref comparison needs its resolved base commit"),
    };
    let diff =
        run_bytes_unlocked("git", diff, root).context("listing files in the comparison scope")?;
    let mut paths: BTreeSet<_> = read_paths(&diff).collect();
    if matches!(scope, ScopeKind::Dot | ScopeKind::Working) {
        let untracked = run_bytes_unlocked(
            "git",
            &["ls-files", "--others", "--exclude-standard", "-z"],
            root,
        )
        .context("listing untracked files in the comparison scope")?;
        paths.extend(read_paths(&untracked));
    }
    Ok(paths.into_iter().collect())
}

fn read_paths(bytes: &[u8]) -> impl Iterator<Item = String> {
    parse_nul_paths(bytes)
        .into_iter()
        .filter(|path| is_safe_repo_path(path))
}
