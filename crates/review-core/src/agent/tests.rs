use review_model::{
    AgentThreadState, Anchor, Message, Origin, PullRequest, Side, Thread, ThreadState,
};

use super::*;
use crate::fakes::sample_pr;

fn create_local_thread(
    id: &str,
    anchor: Anchor,
    state: ThreadState,
    agent: AgentThreadState,
    messages: Vec<Message>,
) -> Thread {
    Thread {
        category: None,
        severity: None,
        id: id.into(),
        origin: Origin::Local,
        anchor,
        state,
        outdated: false,
        messages,
        agent: Some(agent),
        promoted_to: None,
    }
}

fn create_message(author: &str, body: &str, viewer_did_author: bool) -> Message {
    let mut message = Message::create_with_sync("m", author, body, "2026-11-21T00:00:00Z", None);
    message.viewer_did_author = viewer_did_author;
    message
}

fn create_candidate_thread(
    id: &str,
    origin: Origin,
    state: ThreadState,
    agent: AgentThreadState,
    viewer_did_author: bool,
) -> Thread {
    let mut thread = create_local_thread(
        id,
        Anchor::line("src/a.rs", 7),
        state,
        agent,
        vec![create_message("pablo", "Note", viewer_did_author)],
    );
    thread.origin = origin;
    thread
}

#[test]
fn selects_only_open_unsent_local_threads_ending_with_reviewer_message() {
    let threads = vec![
        create_candidate_thread(
            "loc-1",
            Origin::Local,
            ThreadState::Open,
            AgentThreadState::Unsent,
            true,
        ),
        create_candidate_thread(
            "PRRT_1",
            Origin::Github,
            ThreadState::Open,
            AgentThreadState::Unsent,
            true,
        ),
        create_candidate_thread(
            "loc-2",
            Origin::Local,
            ThreadState::Open,
            AgentThreadState::Answered,
            true,
        ),
        create_candidate_thread(
            "loc-3",
            Origin::Local,
            ThreadState::Open,
            AgentThreadState::Unsent,
            false,
        ),
        create_candidate_thread(
            "loc-4",
            Origin::Local,
            ThreadState::Resolved,
            AgentThreadState::Unsent,
            true,
        ),
    ];
    let selected = select_dispatchable_threads(&threads, None);
    assert_eq!(selected.len(), 1);
    assert_eq!(selected[0].id, "loc-1");
}

#[test]
fn targeted_dispatch_includes_open_answered_local_thread_by_id() {
    let answered = create_local_thread(
        "loc-2",
        Anchor::line("src/a.rs", 9),
        ThreadState::Open,
        AgentThreadState::Answered,
        vec![
            create_message("pablo", "Why?", true),
            create_message("agent", "Needed for Send.", false),
        ],
    );
    let threads = vec![answered];
    let targeted = select_dispatchable_threads(&threads, Some("loc-2"));
    assert_eq!(targeted.len(), 1);
    assert_eq!(targeted[0].id, "loc-2");
}

#[test]
fn anchor_labels_format_line_range_file_pr_and_base_side_suffix() {
    assert_eq!(
        build_anchor_label_from_anchor(&Anchor::line("src/a.rs", 7)),
        "src/a.rs:L7"
    );
    assert_eq!(
        build_anchor_label_from_anchor(&Anchor::side_line("src/a.rs", Side::Left, 4)),
        "src/a.rs:L4 (base)"
    );
    assert_eq!(
        build_anchor_label_from_anchor(&Anchor::range("src/a.rs", Side::Right, 7, 9)),
        "src/a.rs:L7-9"
    );
    assert_eq!(
        build_anchor_label_from_anchor(&Anchor::range("src/a.rs", Side::Left, 7, 9)),
        "src/a.rs:L7-9 (base)"
    );
    assert_eq!(
        build_anchor_label_from_anchor(&Anchor::file("src/a.rs")),
        "src/a.rs"
    );
    assert_eq!(build_anchor_label_from_anchor(&Anchor::pr()), "PR");
}

#[test]
fn builds_numbered_batch_prompt_with_history_anchors_and_guide_command() {
    let mut first = create_local_thread(
        "loc-1",
        Anchor::range("src/a.rs", Side::Right, 7, 9),
        ThreadState::Open,
        AgentThreadState::Unsent,
        vec![
            create_message("pablo", "Extract this?", true),
            create_message("agent", "Done in abc1234.", false),
            create_message("pablo", "Also rename the parameter.", true),
        ],
    );
    first.anchor.snapshot = Some("let x = 1;\nlet y = 2;".to_owned());
    let second = create_local_thread(
        "loc-2",
        Anchor::pr(),
        ThreadState::Open,
        AgentThreadState::Unsent,
        vec![create_message("pablo", "Summarize migration risk.", true)],
    );
    let prompt = build_send_prompt_from_threads(&sample_pr(), &[&first, &second]);
    for needle in [
        "Address 2 local review comments",
        "ava-review guide",
        "1. [loc-1] src/a.rs:L7-9",
        "   > let x = 1;\n   > let y = 2;",
        "Thread so far:",
        "New comment: Also rename the parameter.",
        "2. [loc-2] PR",
        "ava-review reply <thread-id> --body",
    ] {
        assert!(prompt.contains(needle), "missing {needle:?} in {prompt}");
    }
    let single = build_send_prompt_from_threads(&sample_pr(), &[&second]);
    assert!(
        single.contains("Address 1 local review comment on PR #"),
        "{single}"
    );
}

#[test]
fn prepass_prompt_references_guide_and_prepass_write() {
    let PullRequest { number, .. } = sample_pr();
    let prompt = build_prepass_prompt_from_pr(&sample_pr());
    assert!(prompt.contains(&format!("PR #{number}")), "{prompt}");
    assert!(prompt.contains("ava-review guide"), "{prompt}");
    assert!(prompt.contains("ava-review prepass-write"), "{prompt}");
}

#[test]
fn conflict_prompt_lists_conflicted_paths_and_forbids_pushing() {
    let paths = vec!["src/a.rs".to_owned(), "src/b.rs".to_owned()];
    let prompt = build_conflict_prompt_from_paths(&sample_pr(), &paths);
    assert!(prompt.contains("PR #7"), "{prompt}");
    assert!(prompt.contains("src/a.rs"), "{prompt}");
    assert!(prompt.contains("src/b.rs"), "{prompt}");
    assert!(
        prompt.contains("Never push and never touch GitHub"),
        "{prompt}"
    );
}
