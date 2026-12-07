//! Validate local threads and their cross-document invariants.

use std::collections::BTreeSet;

use serde_json::{Map, Value};

use crate::{content_hash::is_lower_hex, paths::is_safe_repo_path};

use super::{
    check, check_keys, is_enum, is_timestamp, missing_or_null, nonempty, positive_integer,
};

pub(super) fn validate(root: &Map<String, Value>, errors: &mut Vec<String>) {
    check_keys(root, &["version", "threads"], "root", errors);
    let Some(threads) = root.get("threads").and_then(Value::as_array) else {
        errors.push("root.threads: must be an array".into());
        return;
    };
    let mut ids = Ids::default();
    for (index, thread) in threads.iter().enumerate() {
        validate_thread(thread, &format!("threads[{index}]"), &mut ids, errors);
    }
}

#[derive(Default)]
struct Ids<'a> {
    threads: BTreeSet<&'a str>,
    messages: BTreeSet<&'a str>,
}

fn validate_thread<'a>(
    value: &'a Value,
    location: &str,
    ids: &mut Ids<'a>,
    errors: &mut Vec<String>,
) {
    let Some(thread) = value.as_object() else {
        errors.push(format!("{location}: must be an object"));
        return;
    };
    check_keys(
        thread,
        &[
            "id", "anchor", "state", "outdated", "category", "severity", "messages",
        ],
        location,
        errors,
    );
    check_id(thread, location, "thread", &mut ids.threads, errors);
    validate_anchor(thread.get("anchor"), &format!("{location}.anchor"), errors);
    validate_thread_metadata(thread, location, errors);
    let Some(messages) = thread
        .get("messages")
        .and_then(Value::as_array)
        .filter(|messages| !messages.is_empty())
    else {
        errors.push(format!("{location}.messages: must be a non-empty array"));
        return;
    };
    for (index, message) in messages.iter().enumerate() {
        validate_message(
            message,
            &format!("{location}.messages[{index}]"),
            &mut ids.messages,
            errors,
        );
    }
}

fn validate_thread_metadata(thread: &Map<String, Value>, location: &str, errors: &mut Vec<String>) {
    check(
        is_enum(thread.get("state"), &["open", "resolved"]),
        &format!("{location}.state"),
        "must be 'open' or 'resolved'",
        errors,
    );
    check(
        thread.get("outdated").is_some_and(Value::is_boolean),
        &format!("{location}.outdated"),
        "must be a boolean",
        errors,
    );
    check(
        is_enum(thread.get("category"), &["comment", "finding", "explainer"]),
        &format!("{location}.category"),
        "must be one of comment, finding, explainer",
        errors,
    );
    let severity = thread.get("severity");
    check(
        missing_or_null(severity)
            || is_enum(severity, &["critical", "high", "medium", "low", "nit"]),
        &format!("{location}.severity"),
        "must be null or one of critical, high, medium, low, nit",
        errors,
    );
}

fn check_id<'a>(
    object: &'a Map<String, Value>,
    location: &str,
    kind: &str,
    seen: &mut BTreeSet<&'a str>,
    errors: &mut Vec<String>,
) {
    match nonempty(object.get("id")) {
        None => errors.push(format!("{location}.id: must be a non-empty string")),
        Some(id) if !seen.insert(id) => {
            errors.push(format!("{location}.id: duplicate {kind} id '{id}'"));
        }
        Some(_) => (),
    }
}

fn validate_anchor(value: Option<&Value>, location: &str, errors: &mut Vec<String>) {
    let Some(anchor) = value.and_then(Value::as_object) else {
        errors.push(format!("{location}: must be an object"));
        return;
    };
    check_keys(
        anchor,
        &["kind", "file", "side", "start", "end", "commit", "snapshot"],
        location,
        errors,
    );
    let Some(kind @ ("line" | "range" | "file" | "diff")) =
        anchor.get("kind").and_then(Value::as_str)
    else {
        errors.push(format!(
            "{location}.kind: must be one of line, range, file, diff"
        ));
        return;
    };
    validate_anchor_metadata(anchor, location, errors);
    validate_bounds(anchor, kind, location, errors);
}

fn validate_anchor_metadata(anchor: &Map<String, Value>, location: &str, errors: &mut Vec<String>) {
    check(
        is_enum(anchor.get("side"), &["LEFT", "RIGHT"]),
        &format!("{location}.side"),
        "must be 'LEFT' or 'RIGHT'",
        errors,
    );
    let commit = anchor.get("commit");
    check(
        missing_or_null(commit)
            || commit
                .and_then(Value::as_str)
                .is_some_and(|oid| is_lower_hex(oid, 40) || is_lower_hex(oid, 64)),
        &format!("{location}.commit"),
        "must be null or 40/64 lowercase hex chars",
        errors,
    );
    let snapshot = anchor.get("snapshot");
    check(
        missing_or_null(snapshot) || snapshot.is_some_and(Value::is_string),
        &format!("{location}.snapshot"),
        "must be null or string",
        errors,
    );
}

fn validate_bounds(
    anchor: &Map<String, Value>,
    kind: &str,
    location: &str,
    errors: &mut Vec<String>,
) {
    let file = anchor.get("file");
    if kind == "diff" {
        check(
            missing_or_null(file),
            &format!("{location}.file"),
            "must be null for 'diff' anchor",
            errors,
        );
    } else {
        check(
            file.and_then(Value::as_str).is_some_and(is_safe_repo_path),
            &format!("{location}.file"),
            "must be a safe repo-relative path",
            errors,
        );
    }
    validate_line_numbers(anchor, kind, location, errors);
}

fn validate_line_numbers(
    anchor: &Map<String, Value>,
    kind: &str,
    location: &str,
    errors: &mut Vec<String>,
) {
    let (start, end) = (anchor.get("start"), anchor.get("end"));
    if matches!(kind, "file" | "diff") {
        check(
            missing_or_null(start) && missing_or_null(end),
            location,
            &format!("start and end must be null for '{kind}' anchor"),
            errors,
        );
        return;
    }
    let (Some(start), Some(end)) = (positive_integer(start), positive_integer(end)) else {
        errors.push(format!(
            "{location}: start and end must be positive integers for '{kind}'"
        ));
        return;
    };
    if kind == "line" {
        check(
            start == end,
            &format!("{location}.end"),
            &format!("must equal start ({start}) for 'line' anchor"),
            errors,
        );
    } else {
        check(
            start < end,
            &format!("{location}.start"),
            "must be strictly less than end for 'range' anchor",
            errors,
        );
    }
}

fn validate_message<'a>(
    value: &'a Value,
    location: &str,
    seen: &mut BTreeSet<&'a str>,
    errors: &mut Vec<String>,
) {
    let Some(message) = value.as_object() else {
        errors.push(format!("{location}: must be an object"));
        return;
    };
    check_keys(
        message,
        &[
            "id",
            "author",
            "authorRole",
            "body",
            "createdAt",
            "updatedAt",
        ],
        location,
        errors,
    );
    check_id(message, location, "message", seen, errors);
    for field in ["author", "body"] {
        check(
            nonempty(message.get(field)).is_some(),
            &format!("{location}.{field}"),
            "must be a non-empty string",
            errors,
        );
    }
    check(
        is_enum(message.get("authorRole"), &["human", "agent"]),
        &format!("{location}.authorRole"),
        "must be 'human' or 'agent'",
        errors,
    );
    validate_message_timestamps(message, location, errors);
}

fn validate_message_timestamps(
    message: &Map<String, Value>,
    location: &str,
    errors: &mut Vec<String>,
) {
    for field in ["createdAt", "updatedAt"] {
        check(
            is_timestamp(message.get(field)),
            &format!("{location}.{field}"),
            "must be a valid ISO-8601 timestamp with timezone",
            errors,
        );
    }
}
