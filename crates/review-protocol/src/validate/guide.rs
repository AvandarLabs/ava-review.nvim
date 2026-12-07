//! Validate guides for conformance without requiring a viewer guide model.

use std::collections::BTreeSet;

use serde_json::{Map, Value};

use crate::paths::is_safe_repo_path;

use super::{check, check_keys, is_timestamp, missing_or_null, nonempty, positive_integer};

pub(super) fn validate(root: &Map<String, Value>, errors: &mut Vec<String>) {
    check_keys(
        root,
        &["version", "comparison", "generatedAt", "groups"],
        "root",
        errors,
    );
    check(
        nonempty(root.get("comparison")).is_some(),
        "root.comparison",
        "must be a non-empty string",
        errors,
    );
    check(
        is_timestamp(root.get("generatedAt")),
        "root.generatedAt",
        "must be a valid ISO-8601 timestamp with timezone",
        errors,
    );
    let Some(groups) = root.get("groups").and_then(Value::as_array) else {
        errors.push("root.groups: must be an array".into());
        return;
    };
    let mut numbers = BTreeSet::new();
    let mut paths = BTreeSet::new();
    for (index, group) in groups.iter().enumerate() {
        validate_group(
            group,
            &format!("groups[{index}]"),
            &mut numbers,
            &mut paths,
            errors,
        );
    }
}

fn validate_group<'a>(
    value: &'a Value,
    location: &str,
    numbers: &mut BTreeSet<u64>,
    paths: &mut BTreeSet<&'a str>,
    errors: &mut Vec<String>,
) {
    let Some(group) = value.as_object() else {
        errors.push(format!("{location}: must be an object"));
        return;
    };
    check_keys(
        group,
        &["n", "kind", "ticket", "name", "orient", "files"],
        location,
        errors,
    );
    match positive_integer(group.get("n")) {
        None => errors.push(format!("{location}.n: must be a positive integer")),
        Some(number) if !numbers.insert(number) => {
            errors.push(format!("{location}.n: duplicate group number {number}"));
        }
        Some(_) => (),
    }
    validate_group_metadata(group, location, errors);
    let Some(files) = group.get("files").and_then(Value::as_array) else {
        errors.push(format!("{location}.files: must be an array"));
        return;
    };
    for (index, file) in files.iter().enumerate() {
        let location = format!("{location}.files[{index}]");
        validate_file(file, &location, paths, errors);
    }
}

fn validate_group_metadata(group: &Map<String, Value>, location: &str, errors: &mut Vec<String>) {
    for field in ["kind", "name"] {
        check(
            nonempty(group.get(field)).is_some(),
            &format!("{location}.{field}"),
            "must be a non-empty string",
            errors,
        );
    }
    let ticket = group.get("ticket");
    check(
        missing_or_null(ticket) || nonempty(ticket).is_some(),
        &format!("{location}.ticket"),
        "must be null or a non-empty string",
        errors,
    );
    check(
        group.get("orient").is_some_and(Value::is_string),
        &format!("{location}.orient"),
        "must be a string",
        errors,
    );
}

fn validate_file<'a>(
    value: &'a Value,
    location: &str,
    paths: &mut BTreeSet<&'a str>,
    errors: &mut Vec<String>,
) {
    let Some(file) = value.as_object() else {
        errors.push(format!("{location}: must be an object"));
        return;
    };
    check_keys(file, &["path", "tag"], location, errors);
    match file
        .get("path")
        .and_then(Value::as_str)
        .filter(|path| is_safe_repo_path(path))
    {
        None => errors.push(format!(
            "{location}.path: must be a safe repo-relative path"
        )),
        Some(path) if !paths.insert(path) => {
            errors.push(format!("{location}.path: duplicate file path '{path}'"));
        }
        Some(_) => (),
    }
    check(
        file.get("tag").is_some_and(Value::is_string),
        &format!("{location}.tag"),
        "must be a string",
        errors,
    );
}
