//! Native review skill invocations with an explicit protocol address.

use std::fmt::Write;

use review_model::{AgentKind, Thread};
use review_protocol::{addressing::ScopeKind, identity::ReviewIdentity};

use crate::agent::append_thread_item;

const BOUNDARIES: &str = "Never push, never merge, and never touch GitHub.";

/// Builds the skill prompt for exactly the selected local threads.
pub fn respond(identity: &ReviewIdentity, kind: AgentKind, threads: &[&Thread]) -> String {
    let target = skill_invocation(identity, kind, "respond");
    let ids = threads
        .iter()
        .map(|thread| thread.id.as_str())
        .collect::<Vec<_>>()
        .join(", ");
    let directory = identity.review_dir.display();
    let mut prompt =
        format!("{target}\nHandle only threads {ids}.\nReview directory: {directory}\n\n");
    for (index, thread) in threads.iter().enumerate() {
        append_thread_item(&mut prompt, index + 1, thread);
    }
    let policy = match identity.scope_kind {
        ScopeKind::BaseRef => {
            "run the relevant checks, then create one focused local commit for this round's changes."
        }
        ScopeKind::Dot | ScopeKind::Working => "leave your edits unstaged in this worktree.",
        ScopeKind::Staged => "stage this round's files with git add and do not commit.",
    };
    let _ = writeln!(
        prompt,
        "Git policy for {}: {policy} An explicit instruction from the reviewer overrides this. {BOUNDARIES}",
        identity.comparison
    );
    prompt.push_str("If the review-respond skill is unavailable, run `ava-review guide` and reply to each thread with `ava-review reply <thread-id> --body \"...\"`.");
    prompt
}

/// Builds the local-diff critique prompt for the pinned review.
pub fn critique(identity: &ReviewIdentity, kind: AgentKind) -> String {
    let target = skill_invocation(identity, kind, "critique");
    let directory = identity.review_dir.display();
    format!(
        "{target}\nCritique this checkout as a local-diff target in the current worktree. Do not use the pull-request target flow and do not create a review/pr-<n> worktree.\nReview directory: {directory}\nNever edit code. {BOUNDARIES}\nIf the review-critique skill is unavailable, run `ava-review guide` and write findings with `ava-review prepass-write`."
    )
}

/// Builds the Prepare-mode prompt for the pinned review.
pub fn prep(identity: &ReviewIdentity, kind: AgentKind) -> String {
    let target = skill_invocation(identity, kind, "prep");
    let directory = identity.review_dir.display();
    format!(
        "{target}\nRun Prepare mode for this review: write the guide, summary, test plan, and explainer threads.\nReview directory: {directory}\n{BOUNDARIES}"
    )
}

fn skill_invocation(identity: &ReviewIdentity, kind: AgentKind, skill: &str) -> String {
    let prefix = match kind {
        AgentKind::Claude => '/',
        AgentKind::Codex => '$',
    };
    let repo = quote_shell_word(&identity.repo_root.to_string_lossy());
    let comparison = quote_shell_word(&identity.comparison);
    format!("{prefix}review-{skill} --repo {repo} --comparison {comparison}")
}

fn quote_shell_word(value: &str) -> String {
    if !value.is_empty()
        && value
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || b"_./@%+=:,-".contains(&byte))
    {
        value.to_owned()
    } else {
        format!("'{}'", value.replace('\'', "'\"'\"'"))
    }
}
