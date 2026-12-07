//! `git remote get-url origin` to `(owner, repo)`, reproducing the helper's
//! two Python regular expressions (URL form first, then SCP form).

use super::digits::is_python_decimal_digit;
use super::{is_python_whitespace, strip_python_whitespace};

const URL_SCHEMES: [&str; 4] = ["ssh://", "https://", "http://", "git://"];

/// The lowercased `(owner, repo)` an origin URL names, or `None` when it does
/// not name exactly two valid segments.
#[must_use]
pub fn parse_origin_owner_repo(origin_url: &str) -> Option<(String, String)> {
    let trimmed = strip_python_whitespace(origin_url);
    if trimmed.is_empty() {
        return None;
    }
    let raw_path = match_url_remote(trimmed).or_else(|| match_scp_remote(trimmed))?;
    let without_slash = raw_path.strip_suffix('/').unwrap_or(raw_path);
    let without_git = strip_git_suffix(without_slash);
    let mut parts = without_git.split('/');
    let (owner, repo) = (parts.next()?, parts.next()?);
    if parts.next().is_some() || !is_valid_segment(owner) || !is_valid_segment(repo) {
        return None;
    }
    Some((owner.to_ascii_lowercase(), repo.to_ascii_lowercase()))
}

/// `^(?:ssh|https|http|git)://(?:[^/@\s]+@)?[^/:\s]+(?::\d+)?/(.+)$`
fn match_url_remote(text: &str) -> Option<&str> {
    let rest = URL_SCHEMES
        .iter()
        .find_map(|scheme| text.strip_prefix(scheme))?;
    let slash = rest.find('/')?;
    let (authority, path) = (&rest[..slash], &rest[slash + 1..]);
    let is_authority_valid = is_host_port(authority)
        || authority.split_once('@').is_some_and(|(user, host)| {
            !user.is_empty() && !user.chars().any(is_python_whitespace) && is_host_port(host)
        });
    (is_authority_valid && !path.is_empty() && !path.contains('\n')).then_some(path)
}

/// `[^/:\s]+(?::\d+)?` matched against the whole text.
fn is_host_port(text: &str) -> bool {
    let (host, port) = text
        .split_once(':')
        .map_or((text, None), |(host, port)| (host, Some(port)));
    let is_host_valid = !host.is_empty()
        && !host
            .chars()
            .any(|character| character == '/' || is_python_whitespace(character));
    is_host_valid
        && port
            .is_none_or(|digits| !digits.is_empty() && digits.chars().all(is_python_decimal_digit))
}

/// `^(?:[^/@:\s]+@)?[^/:\s]+:([^/\s].*)$`
fn match_scp_remote(text: &str) -> Option<&str> {
    let colon = text.find(':')?;
    let (prefix, path) = (&text[..colon], &text[colon + 1..]);
    let is_prefix_valid = !prefix.is_empty()
        && !prefix
            .chars()
            .any(|character| character == '/' || is_python_whitespace(character));
    let first = path.chars().next()?;
    (is_prefix_valid && first != '/' && !is_python_whitespace(first) && !path.contains('\n'))
        .then_some(path)
}

fn strip_git_suffix(path: &str) -> &str {
    let split = path.len().saturating_sub(4);
    match (path.get(..split), path.get(split..)) {
        (Some(head), Some(tail)) if tail.eq_ignore_ascii_case(".git") => head,
        _ => path,
    }
}

fn is_valid_segment(segment: &str) -> bool {
    !matches!(segment, "" | "." | "..")
        && segment.bytes().all(|byte| (33..=126).contains(&byte))
        && !segment.contains(['/', '\\'])
}
