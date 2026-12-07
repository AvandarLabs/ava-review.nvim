//! Unit tests for unlinked local worktree review mode on `ReviewSession`.

use review_model::{
    AgentKind, AgentThreadState, Anchor, Event, LocalReviewContext, Origin, PrepassFinding,
    ReviewEvent, SyncState, ViewMode, ViewedState,
};

use super::test_support::{Fakes, find_file_row};

fn sample_local_context() -> LocalReviewContext {
    LocalReviewContext {
        comparison: String::new(),
        scope_kind: None,
        branch: "feat/local-mode".into(),
        base_ref: "develop".into(),
        base_sha: "base000".into(),
        repo: Some("octo/widgets".into()),
    }
}

fn assert_unlinked_pr_error<T: std::fmt::Debug>(result: anyhow::Result<T>) {
    let error = result.unwrap_err().to_string();
    assert!(
        error.contains("not linked to a GitHub pull request yet"),
        "unexpected error: {error}"
    );
}

#[test]
fn open_local_populates_files_diffs_and_stream_without_calling_forge() {
    let fakes = Fakes::new(100);
    fakes.forge.fail_with(Some("forge must not be called"));
    fakes.workspace.put_base("src/a.rs", "fn a() {}\n");
    fakes
        .workspace
        .put_disk("src/a.rs", "fn a() {\n    println!(\"hi\");\n}\n");
    fakes
        .workspace
        .put_disk("src/new.rs", "pub const X: u8 = 1;\n");

    let mut session = fakes.open_local(sample_local_context());
    let view = session.view();
    assert!(!session.is_linked());
    assert!(view.pr.is_none());
    assert_eq!(view.local_context, Some(sample_local_context()));
    assert_eq!(view.sync, SyncState::Never);
    assert_eq!(view.files.len(), 2);
    assert!(view.files.iter().all(|row| row.is_local_only));

    let diff = session.file_diff("src/a.rs").expect("file_diff succeeds");
    assert_ne!(diff.added.len(), 0);
    let stream = session.stream(ViewMode::Unified).expect("stream succeeds");
    assert_ne!(stream.rows.len(), 0);
}

#[test]
fn local_mode_persists_local_viewed_and_dismisses_on_disk_edit() {
    let fakes = Fakes::new(100);
    fakes.forge.fail_with(Some("forge must not be called"));
    fakes.workspace.put_base("src/a.rs", "fn a() {}\n");
    fakes
        .workspace
        .put_disk("src/a.rs", "fn a() {\n    println!(\"hi\");\n}\n");

    let mut session = fakes.open_local(sample_local_context());
    let events = session.subscribe();
    let updated = session
        .set_viewed("src/a.rs", true)
        .expect("local set_viewed succeeds");
    assert_eq!(
        find_file_row(&updated, "src/a.rs").viewed,
        ViewedState::Viewed
    );
    assert_eq!(fakes.forge.viewed_calls(), Vec::<(String, bool)>::new());
    assert_eq!(
        fakes
            .store
            .saved()
            .local
            .local_viewed
            .get("src/a.rs")
            .copied(),
        Some(ViewedState::Viewed)
    );
    assert!(matches!(
        events.try_recv().ok(),
        Some(Event::ViewedChanged { .. })
    ));

    fakes
        .workspace
        .put_disk("src/a.rs", "fn a() {\n    println!(\"changed\");\n}\n");
    let refreshed = session.refresh_worktree(&[]).expect("refresh succeeds");
    assert_eq!(
        find_file_row(&refreshed, "src/a.rs").viewed,
        ViewedState::Dismissed
    );
}

#[test]
fn local_mode_refuses_all_github_only_operations_and_returns_empty_mentions() {
    let fakes = Fakes::new(100);
    fakes.workspace.put_base("src/a.rs", "old\n");
    fakes.workspace.put_disk("src/a.rs", "new\n");
    let mut session = fakes.open_local(sample_local_context());

    assert_eq!(session.mentions(), []);

    let (local_thread, _) = session
        .comment_with_origin(Anchor::line("src/a.rs", 1), "local note", Origin::Local)
        .expect("local comment succeeds");

    assert_unlinked_pr_error(session.comment(Anchor::line("src/a.rs", 1), "github note"));
    assert_unlinked_pr_error(session.promote_thread(&local_thread.id, "promoted"));
    assert_unlinked_pr_error(session.suggest_from_edit("src/a.rs", "fixed\n", 1, None));
    assert_unlinked_pr_error(session.submit_preview());
    assert_unlinked_pr_error(session.submit_review(ReviewEvent::Comment, "lgtm"));
    assert_unlinked_pr_error(session.push());
    assert_unlinked_pr_error(session.retry_message(&local_thread.messages[0].id));
    assert_unlinked_pr_error(
        session.prepare_conflict_resolution(&["src/a.rs".into()], AgentKind::Claude),
    );
}

#[test]
fn local_mode_agent_send_includes_branch_context_and_transitions_thread_states() {
    let fakes = Fakes::new(200);
    fakes.workspace.put_base("src/a.rs", "fn a() {}\n");
    fakes.workspace.put_disk("src/a.rs", "fn a() { 1 }\n");
    let mut session = fakes.open_local(sample_local_context());

    let (thread, _) = session
        .comment_with_origin(Anchor::line("src/a.rs", 1), "simplify", Origin::Local)
        .expect("local comment succeeds");
    assert_eq!(thread.origin, Origin::Local);

    let dispatch = session
        .prepare_send(None, AgentKind::Codex)
        .expect("prepare_send succeeds");
    assert_eq!(dispatch.thread_ids, vec![thread.id.clone()]);
    assert!(dispatch.prompt.contains("feat/local-mode"));
    assert!(dispatch.prompt.contains("develop"));
    assert!(
        dispatch
            .prompt
            .contains("Keep edits unstaged in this worktree")
    );

    let (round, _) = session
        .confirm_send(
            dispatch.round,
            dispatch.kind,
            &dispatch.thread_ids,
            &dispatch.prompt,
        )
        .expect("confirm_send succeeds");
    assert_eq!(round.round, 1);
    assert_eq!(
        session.threads()[0].agent,
        Some(AgentThreadState::Sent { round: 1 })
    );

    let (replied_thread, _) = session
        .agent_reply(&thread.id, "Simplified.", None)
        .expect("agent_reply succeeds");
    assert_eq!(replied_thread.agent, Some(AgentThreadState::Answered));
}

#[test]
fn local_mode_prepass_includes_branch_context_and_writes_local_findings() {
    let fakes = Fakes::new(200);
    fakes.workspace.put_base("src/a.rs", "fn a() {}\n");
    fakes.workspace.put_disk("src/a.rs", "fn a() { 1 }\n");
    let mut session = fakes.open_local(sample_local_context());

    let plan = session
        .prepare_agent_launch(AgentKind::Codex)
        .expect("agent launch plan succeeds");
    assert!(!plan.is_resume);
    assert_ne!(plan.session_id, "");

    let prepass = session
        .prepare_prepass(AgentKind::Codex)
        .expect("prepare_prepass succeeds");
    assert!(prepass.prompt.contains("feat/local-mode"));
    assert!(prepass.prompt.contains("develop"));

    let (created, _) = session
        .prepass_write(vec![PrepassFinding {
            category: None,
            severity: None,
            anchor: Anchor::line("src/a.rs", 1),
            body: "check edge case".into(),
            author: None,
        }])
        .expect("prepass_write succeeds");
    assert_eq!(created.len(), 1);
}

#[test]
fn local_mode_refreshes_base_sha_when_base_ref_moves() {
    let fakes = Fakes::new(300);
    fakes.workspace.set_ref_sha("develop", "base000");
    fakes.workspace.put_base("src/a.rs", "v1\n");
    fakes.workspace.put_disk("src/a.rs", "v2\n");
    let mut session = fakes.open_local(sample_local_context());
    assert_eq!(
        session
            .view()
            .local_context
            .as_ref()
            .map(|context| context.base_sha.as_str()),
        Some("base000")
    );

    fakes.workspace.set_ref_sha("develop", "newbase99");
    let refreshed = session.refresh_worktree(&[]).expect("refresh succeeds");
    assert_eq!(
        refreshed
            .local_context
            .as_ref()
            .map(|context| context.base_sha.as_str()),
        Some("newbase99")
    );
    assert!(fakes.workspace.merge_base_calls() >= 2);
}
