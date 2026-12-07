//! Convert a leading legacy severity tag into the canonical field.

use crate::{addressing::is_python_whitespace, documents::threads::Severity};

/// Return a recognized leading severity and the body without the tag.
#[must_use]
pub fn split_leading_severity_tag(body: &str) -> (Option<Severity>, String) {
    let Some((tag, remainder)) = body
        .trim_start_matches(is_python_whitespace)
        .strip_prefix('[')
        .and_then(|text| text.split_once(']'))
    else {
        return (None, body.to_owned());
    };
    let severity = match tag.to_ascii_lowercase().as_str() {
        "critical" => Severity::Critical,
        "high" => Severity::High,
        "medium" => Severity::Medium,
        "low" => Severity::Low,
        "nit" => Severity::Nit,
        _ => return (None, body.to_owned()),
    };
    (
        Some(severity),
        remainder
            .trim_start_matches(is_python_whitespace)
            .to_owned(),
    )
}
