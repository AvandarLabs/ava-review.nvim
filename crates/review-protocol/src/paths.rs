//! Validation for repo-relative paths shared by both protocol documents.

/// Whether `path` is a safe POSIX repo-relative file path (SPEC 2).
#[must_use]
pub fn is_safe_repo_path(path: &str) -> bool {
    if path.is_empty()
        || path.starts_with('/')
        || path.ends_with('/')
        || path.contains(['\\', '\0', '\r', '\n'])
    {
        return false;
    }
    path.split('/')
        .all(|segment| !matches!(segment, "" | "." | "..") && !segment.eq_ignore_ascii_case(".git"))
}
