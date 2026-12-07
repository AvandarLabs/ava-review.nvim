use anyhow::{Context, Result, bail};
use review_core::agent::is_forbidden_github_thread_target;
use review_core::{
    ports::{CanonicalStore, Clock, ReviewStore, SystemClock},
    protocol_thread_to_wire,
};
use review_protocol::{
    delta::threads::{MessageDraft, ThreadsDelta},
    documents::threads::AuthorRole,
};
use review_store_fs::{FsCanonicalStore, FsStore};
use serde_json::json;

use super::socket_client::{TargetContext, execute_via_socket_or_store};
use crate::prompt::{self, Question};
use crate::theme::Theme;

/// Runs `ava-review reply`: appends an agent reply to a local thread.
pub fn run(thread_id: Option<&str>, body: Option<&str>, target: TargetContext<'_>) -> Result<()> {
    let target_thread_id = get_thread_id_from_flag_or_prompt(thread_id, target.theme)?;
    let reply_body = get_body_from_flag_or_prompt(body, target.theme)?;
    if reply_body.trim().is_empty() {
        bail!("reply body cannot be empty");
    }
    let output = execute_via_socket_or_store(
        target,
        "agentReply",
        &json!({ "threadId": target_thread_id, "body": reply_body }),
        Ok,
        |store, canonical| reply_via_store(store, canonical, &target_thread_id, &reply_body),
    )?;
    println!(
        "{}",
        serde_json::to_string(&output).context("serializing reply output")?
    );
    Ok(())
}

fn get_thread_id_from_flag_or_prompt(flag: Option<&str>, theme: Theme) -> Result<String> {
    if let Some(thread_id) = flag {
        return Ok(thread_id.to_owned());
    }
    let question = Question::new(
        "thread id",
        "Which local thread id (e.g. thr-0123456789ab)?",
        "<THREAD_ID>",
    );
    prompt::ask(&question, theme)
}

fn get_body_from_flag_or_prompt(flag: Option<&str>, theme: Theme) -> Result<String> {
    if let Some(body) = flag {
        return Ok(body.to_owned());
    }
    let question = Question::new("reply body", "Reply message?", "--body <BODY>");
    prompt::ask(&question, theme)
}

fn reply_via_store(
    store: &FsStore,
    canonical: &FsCanonicalStore,
    thread_id: &str,
    body: &str,
) -> Result<serde_json::Value> {
    let snapshot = store.load().context("loading review state for reply")?;
    if is_forbidden_github_thread_target(
        thread_id,
        &snapshot.registry.id_map,
        &snapshot.registry.threads,
    ) {
        bail!(
            "refusing to reply to GitHub thread {thread_id}: agent replies are allowed only on local threads"
        );
    }
    let timestamp = review_protocol::timestamp::format_unix_seconds_to_rfc3339(SystemClock.now());
    let message = MessageDraft {
        id: None,
        author: "agent".into(),
        author_role: AuthorRole::Agent,
        body: body.into(),
        created_at: None,
        updated_at: None,
    };
    let applied = canonical
        .apply_threads_delta(
            &ThreadsDelta::AppendMessage {
                thread_id: thread_id.into(),
                message,
            },
            &timestamp,
        )
        .with_context(|| format!("recording agent reply to local thread {thread_id}"))?;
    let updated = applied
        .document
        .threads
        .iter()
        .find(|thread| thread.id == thread_id)
        .context("updated local thread is missing")?;
    let private = snapshot
        .local
        .threads
        .iter()
        .find(|thread| thread.id == thread_id);
    Ok(json!({ "thread": protocol_thread_to_wire(updated, private) }))
}
