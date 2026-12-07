//! Validate the shared viewed map and each path's record.

use serde_json::{Map, Value};

use crate::{content_hash::is_lower_hex, paths::is_safe_repo_path};

use super::{check, check_keys, is_enum, is_timestamp};

pub(super) fn validate(root: &Map<String, Value>, errors: &mut Vec<String>) {
    check_keys(root, &["version", "files"], "root", errors);
    let Some(files) = root.get("files").and_then(Value::as_object) else {
        errors.push("root.files: must be an object".into());
        return;
    };
    for (path, entry) in files {
        validate_entry(path, entry, errors);
    }
}

fn validate_entry(path: &str, value: &Value, errors: &mut Vec<String>) {
    let location = format!("files[{path:?}]");
    check(
        is_safe_repo_path(path),
        &location,
        "key must be a safe repo-relative path",
        errors,
    );
    let Some(entry) = value.as_object() else {
        errors.push(format!("{location}: must be an object"));
        return;
    };
    check_keys(
        entry,
        &["state", "contentHash", "updatedAt", "source"],
        &location,
        errors,
    );
    check(
        is_enum(entry.get("state"), &["VIEWED", "UNVIEWED", "DISMISSED"]),
        &format!("{location}.state"),
        "must be one of VIEWED, UNVIEWED, DISMISSED",
        errors,
    );
    check(
        entry.get("contentHash").is_some_and(valid_hash),
        &format!("{location}.contentHash"),
        "must be null, 'deleted', or 'sha256:<64-hex>'",
        errors,
    );
    check(
        is_timestamp(entry.get("updatedAt")),
        &format!("{location}.updatedAt"),
        "must be a valid ISO-8601 timestamp with timezone",
        errors,
    );
    check(
        is_enum(entry.get("source"), &["local", "github"]),
        &format!("{location}.source"),
        "must be 'local' or 'github'",
        errors,
    );
}

fn valid_hash(value: &Value) -> bool {
    value.is_null()
        || value.as_str().is_some_and(|text| {
            text == "deleted"
                || text
                    .strip_prefix("sha256:")
                    .is_some_and(|hex| is_lower_hex(hex, 64))
        })
}
