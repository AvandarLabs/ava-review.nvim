//! Parsing `(owner, repo)` coordinates from Git remote URLs.

use std::path::Path;

/// Infers `owner/name` from `directory`'s `origin` git remote without network calls.
#[must_use]
pub fn infer_origin_repo(directory: &Path) -> Option<String> {
    let url = crate::process::run("git", &["remote", "get-url", "origin"], directory).ok()?;
    let (owner, name) = parse_owner_repo_from_remote_url(url.trim())?;
    Some(format!("{owner}/{name}"))
}

/// Parses `(owner, repo)` from an HTTP(S), SSH, or Git remote URL, returning
/// `None` for unsupported schemes, local paths, or malformed repository segments.
///
/// Use it when matching a repository's remote URL against expected GitHub
/// coordinates, for example validating managed clones or cross-repository pushes.
#[must_use]
pub fn parse_owner_repo_from_remote_url(url: &str) -> Option<(String, String)> {
    let trimmed = strip_git_suffix(url.trim().trim_end_matches('/'));
    let path_part = if let Some((scheme, after_scheme)) = trimmed.split_once("://") {
        let is_supported_scheme = matches!(
            scheme.to_ascii_lowercase().as_str(),
            "http" | "https" | "ssh" | "git" | "git+ssh"
        );
        if !is_supported_scheme {
            return None;
        }
        let (host, path) = after_scheme.split_once('/')?;
        if host.is_empty() {
            return None;
        }
        path
    } else if let Some((host, path)) = trimmed.split_once(':') {
        if host.len() <= 1 || host.contains(['/', '\\']) {
            return None;
        }
        path
    } else {
        return None;
    };
    let mut segments = path_part.trim_start_matches('/').split('/');
    let owner = segments.next().filter(|part| is_plain_repo_segment(part))?;
    let repo = segments.next().filter(|part| is_plain_repo_segment(part))?;
    segments
        .next()
        .is_none()
        .then(|| (owner.to_owned(), repo.to_owned()))
}

fn strip_git_suffix(value: &str) -> &str {
    if value.len() > 4
        && value.as_bytes()[value.len() - 4..].eq_ignore_ascii_case(b".git")
        && let Some(prefix) = value.get(..value.len() - 4)
    {
        prefix
    } else {
        value
    }
}

fn is_plain_repo_segment(segment: &str) -> bool {
    !segment.is_empty() && segment != "." && segment != ".."
}
