use std::env;
use std::fs::File;
use std::io::{self, Read};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result, bail};
use review_core::reanchor::{
    capture_workspace_snapshot, normalize_prepass_anchor, validate_anchor_file,
};
use review_core::{
    anchor_to_protocol,
    ports::{CanonicalStore, Clock, ReviewStore, SystemClock},
    protocol_thread_to_wire,
};
use review_model::{AnchorKind, PrepassFinding, Side};
use review_protocol::{
    delta::threads::{MessageDraft, ThreadDraft, ThreadsDelta},
    documents::threads::{AuthorRole, Category},
    severity_tag::split_leading_severity_tag,
};
use review_store_fs::{FsCanonicalStore, FsStore};
use review_workspace_git::GitWorkspace;
use serde_json::{Value, json};

use super::socket_client::{TargetContext, execute_via_socket_or_store};

const MAX_PREPASS_INPUT_BYTES: u64 = 512 * 1024;
const MAX_SOCKET_WIRE_BYTES: usize = 1_048_576 - 256;

/// Runs `ava-review prepass-write`: validates findings JSON and creates answered local threads.
pub fn run(input: Option<&Path>, target: TargetContext<'_>) -> Result<()> {
    let findings = read_findings(input)?;
    let normalized = validate_and_normalize_findings(&findings)?;
    let params = json!({ "findings": &normalized });
    ensure_wire_payload_fits(&params)?;
    let output =
        execute_via_socket_or_store(target, "prepassWrite", &params, Ok, |store, canonical| {
            write_findings_to_store(store, canonical, normalized)
        })?;
    println!(
        "{}",
        serde_json::to_string(&output).context("serializing prepass-write output")?
    );
    Ok(())
}

fn ensure_wire_payload_fits(params: &Value) -> Result<()> {
    let envelope = json!({
        "jsonrpc": "2.0",
        "id": 1,
        "method": "prepassWrite",
        "params": params,
    });
    let encoded_len = serde_json::to_vec(&envelope)
        .context("encoding pre-pass findings payload")?
        .len();
    if encoded_len > MAX_SOCKET_WIRE_BYTES {
        bail!("pre-pass findings exceed 1 MiB daemon socket payload limit");
    }
    Ok(())
}

fn read_findings(input: Option<&Path>) -> Result<Vec<PrepassFinding>> {
    let bytes = match input {
        Some(path) => {
            let file = File::open(path).with_context(|| format!("opening {}", path.display()))?;
            read_bounded_bytes(file, &path.display().to_string())?
        }
        None => read_bounded_bytes(io::stdin().lock(), "stdin")?,
    };
    if bytes.iter().all(u8::is_ascii_whitespace) {
        bail!("expected a JSON array of findings");
    }
    serde_json::from_slice(&bytes).context("parsing pre-pass findings JSON array")
}

fn read_bounded_bytes(reader: impl Read, source: &str) -> Result<Vec<u8>> {
    let mut bytes = Vec::new();
    let limit = MAX_PREPASS_INPUT_BYTES + 1;
    reader
        .take(limit)
        .read_to_end(&mut bytes)
        .with_context(|| format!("reading {source}"))?;
    if u64::try_from(bytes.len()).unwrap_or(u64::MAX) > MAX_PREPASS_INPUT_BYTES {
        bail!("{source} exceeds maximum pre-pass input size");
    }
    Ok(bytes)
}

fn validate_and_normalize_findings(findings: &[PrepassFinding]) -> Result<Vec<PrepassFinding>> {
    let mut prepared = Vec::new();
    for finding in findings {
        if finding.body.trim().is_empty() {
            continue;
        }
        let anchor = normalize_prepass_anchor(finding.anchor.clone())?;
        let author = finding
            .author
            .as_deref()
            .map(str::trim)
            .filter(|name| !name.is_empty())
            .map(str::to_owned);
        prepared.push(PrepassFinding {
            category: finding.category,
            severity: finding.severity,
            anchor,
            body: finding.body.clone(),
            author,
        });
    }
    Ok(prepared)
}

fn write_findings_to_store(
    store: &FsStore,
    canonical: &FsCanonicalStore,
    mut prepared: Vec<PrepassFinding>,
) -> Result<Value> {
    if prepared.is_empty() {
        return Ok(json!({ "threads": [] }));
    }
    let snapshot = store
        .load()
        .context("loading review state for pre-pass write")?;
    if !snapshot.files.is_empty() {
        for finding in &prepared {
            validate_anchor_file(&snapshot.files, &finding.anchor)?;
        }
    }
    populate_disk_snapshots(snapshot.session.worktree.as_deref(), &mut prepared);
    let timestamp = review_protocol::timestamp::format_unix_seconds_to_rfc3339(SystemClock.now());
    let drafts = prepared.into_iter().filter_map(to_thread_draft).collect();
    let created =
        canonical.apply_threads_delta(&ThreadsDelta::CreateThreads(drafts), &timestamp)?;
    let threads = created
        .document
        .threads
        .iter()
        .filter(|thread| created.created_thread_ids.contains(&thread.id))
        .map(|thread| protocol_thread_to_wire(thread, None))
        .collect::<Vec<_>>();
    Ok(json!({ "threads": threads }))
}

fn to_thread_draft(finding: PrepassFinding) -> Option<ThreadDraft> {
    let (tag, body) = split_leading_severity_tag(&finding.body);
    (!body.trim().is_empty()).then(|| ThreadDraft {
        id: None,
        anchor: anchor_to_protocol(finding.anchor),
        outdated: false,
        category: finding.category.unwrap_or(Category::Finding),
        severity: finding.severity.or(tag),
        messages: vec![MessageDraft {
            id: None,
            author: finding.author.unwrap_or_else(|| "agent".into()),
            author_role: AuthorRole::Agent,
            body,
            created_at: None,
            updated_at: None,
        }],
    })
}

fn populate_disk_snapshots(worktree: Option<&str>, prepared: &mut [PrepassFinding]) {
    let worktree_root = worktree
        .map(PathBuf::from)
        .filter(|path| path.is_dir())
        .or_else(|| env::current_dir().ok());
    let Some(workspace) = worktree_root.and_then(|root| GitWorkspace::open(&root).ok()) else {
        return;
    };
    for finding in prepared {
        if finding.anchor.side == Side::Right
            && matches!(finding.anchor.kind, AnchorKind::Line | AnchorKind::Range)
            && let Some(path) = finding.anchor.file.as_deref()
        {
            finding.anchor.snapshot = capture_workspace_snapshot(&workspace, path, &finding.anchor);
        }
    }
}
