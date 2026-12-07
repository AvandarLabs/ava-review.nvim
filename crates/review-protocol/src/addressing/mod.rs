//! Deterministic review directory addressing, ported function for function
//! from the reference helper's `addressing.py`.

mod digits;
pub mod origin;

use std::path::{Path, PathBuf};

use anyhow::{Result, bail};
use serde::{Deserialize, Serialize};

/// The application directory under the XDG state home.
pub const APP_NAMESPACE: &str = "ava-review";
const FNV1A_OFFSET_BASIS: u32 = 0x811c_9dc5;
const FNV1A_PRIME: u32 = 0x0100_0193;

/// What a comparison label compares, as M1 names it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ScopeKind {
    /// `<base-ref>...HEAD`.
    BaseRef,
    /// `.`: `git diff HEAD` plus untracked files.
    Dot,
    /// `working`: `git diff` plus untracked files.
    Working,
    /// `staged`: `git diff --staged`.
    Staged,
}

/// The canonical label and directory keys of one comparison.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScopeParts {
    /// The trimmed, canonical comparison label.
    pub comparison: String,
    /// `dot`, `working`, `staged`, or `at-<slug>`.
    pub scope_slug: String,
    /// The scope directory name.
    pub scope_key: String,
    /// Which of the four M1 scopes the label is.
    pub kind: ScopeKind,
}

/// 32-bit FNV-1a of `payload` as 8 lowercase hex digits (SPEC 1.2).
#[must_use]
pub fn fnv1a_32_hex(payload: &[u8]) -> String {
    let digest = payload.iter().fold(FNV1A_OFFSET_BASIS, |digest, byte| {
        (digest ^ u32::from(*byte)).wrapping_mul(FNV1A_PRIME)
    });
    format!("{digest:08x}")
}

/// Folds `value` to lowercase ASCII alphanumerics joined by single dashes,
/// truncated to `max_len`, or `fallback` when nothing remains (SPEC 1.2).
#[must_use]
pub fn slugify(value: &str, max_len: usize, fallback: &str) -> String {
    let slug = value
        .split(|character: char| !character.is_ascii_alphanumeric())
        .filter(|part| !part.is_empty())
        .collect::<Vec<_>>()
        .join("-")
        .to_ascii_lowercase();
    let trimmed = &slug;
    let truncated = if trimmed.len() > max_len {
        trimmed[..max_len].trim_end_matches('-')
    } else {
        trimmed
    };
    if truncated.is_empty() {
        fallback.to_owned()
    } else {
        truncated.to_owned()
    }
}

/// Whether Python's `str.isspace()` is true for `character`: Unicode
/// `White_Space` plus the four information separators U+001C to U+001F.
#[must_use]
pub fn is_python_whitespace(character: char) -> bool {
    character.is_whitespace() || ('\u{1c}'..='\u{1f}').contains(&character)
}

/// `value` with Python `str.strip()` applied.
#[must_use]
pub fn strip_python_whitespace(value: &str) -> &str {
    value.trim_matches(is_python_whitespace)
}

/// `<xdg>/ava-review` when `xdg_state_home` is absolute, else
/// `<home>/.local/state/ava-review` (SPEC 1.1).
#[must_use]
pub fn resolve_state_root(xdg_state_home: Option<&Path>, home: &Path) -> PathBuf {
    match xdg_state_home {
        Some(xdg) if xdg.is_absolute() => xdg.join(APP_NAMESPACE),
        _ => home.join(".local").join("state").join(APP_NAMESPACE),
    }
}

/// `<owner>/<repo>` from `origin`, else `_local/<slug>-<fnv1a(common_dir)>`
/// where the slug names the common dir's parent only when the common dir's
/// own basename is exactly `.git` (the helper's rule).
pub fn build_repo_key(origin_url: Option<&str>, common_git_dir: &Path) -> Result<String> {
    let common_text = require_utf8_path("the common Git directory", common_git_dir)?;
    if let Some((owner, repo)) = origin_url
        .filter(|url| !url.is_empty())
        .and_then(origin::parse_origin_owner_repo)
    {
        return Ok(format!("{owner}/{repo}"));
    }
    let own_name = common_git_dir
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("");
    let parent_name = common_git_dir
        .parent()
        .and_then(Path::file_name)
        .and_then(|name| name.to_str())
        .unwrap_or("");
    let directory_name = if own_name == ".git" && !parent_name.is_empty() {
        parent_name
    } else {
        own_name
    };
    Ok(format!(
        "_local/{}-{}",
        slugify(directory_name, 32, "repo"),
        fnv1a_32_hex(common_text.as_bytes())
    ))
}

/// `(branch_slug, branch_key)` with `branch_key = <slug>-<fnv1a(branch)>`.
#[must_use]
pub fn build_branch_key(branch: &str) -> (String, String) {
    let branch_slug = slugify(branch, 40, "branch");
    let branch_key = format!("{branch_slug}-{}", fnv1a_32_hex(branch.as_bytes()));
    (branch_slug, branch_key)
}

/// The canonical label, slug, and key of `comparison` (SPEC 1.4).
pub fn build_scope_parts(comparison: &str) -> Result<ScopeParts> {
    let canonical = strip_python_whitespace(comparison);
    let (scope_slug, scope_key, kind) = match canonical {
        "" => bail!("the comparison scope must not be empty"),
        "." => ("dot".to_owned(), "dot".to_owned(), ScopeKind::Dot),
        "working" => (
            "working".to_owned(),
            "working".to_owned(),
            ScopeKind::Working,
        ),
        "staged" => ("staged".to_owned(), "staged".to_owned(), ScopeKind::Staged),
        label => {
            let slug = format!("at-{}", slugify(label, 37, "diff"));
            let key = format!("{slug}-{}", fnv1a_32_hex(label.as_bytes()));
            (slug, key, ScopeKind::BaseRef)
        }
    };
    Ok(ScopeParts {
        comparison: canonical.to_owned(),
        scope_slug,
        scope_key,
        kind,
    })
}

pub(crate) fn require_utf8_path<'a>(label: &str, path: &'a Path) -> Result<&'a str> {
    path.to_str().ok_or_else(|| {
        anyhow::anyhow!(
            "{label} {} is not valid UTF-8; the review protocol requires UTF-8 paths and names",
            path.to_string_lossy()
        )
    })
}
