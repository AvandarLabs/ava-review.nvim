//! Builds the read models frontends draw. Pure functions only.

pub mod companion;

use std::collections::BTreeSet;

use review_model::{
    AnchorKind, ChangedFile, FileRow, LocalReviewContext, MessageSync, Origin, PullRequest,
    SessionView, SyncState, Thread, ViewedState, WorktreeStatus,
};

use crate::comments::count_code_threads;
use crate::tree::create_file_tree_from_paths;

/// Borrowed session snapshot passed to [`session_view`] to build a [`SessionView`].
#[derive(Debug, Clone, Copy)]
pub struct SessionViewInput<'a> {
    /// Linked pull request metadata, when synced.
    pub pr: Option<&'a PullRequest>,
    /// Unlinked local worktree review context, when not linked to a pull request.
    pub local_context: Option<&'a LocalReviewContext>,
    /// Effective changed files paired with whether each file is local-only.
    pub files: &'a [(ChangedFile, bool)],
    /// All active GitHub and local review threads.
    pub threads: &'a [Thread],
    /// Current forge synchronization state.
    pub sync: &'a SyncState,
    /// Total queued forge viewed marks and comment operations.
    pub queued_count: usize,
    /// Current dirty and ahead/behind status of the local worktree.
    pub worktree_status: &'a WorktreeStatus,
    /// Sidebar directory paths currently collapsed by the reviewer.
    pub collapsed_directories: &'a BTreeSet<String>,
}

/// Builds and returns the [`SessionView`] read model from session state.
///
/// Populates file rows, directory tree, thread/draft/viewed/queue counts,
/// sync state, worktree status, and collapsed directories. Use it whenever
/// assembling a status snapshot for frontends to render, such as for an
/// initial view response or a session-change event.
#[must_use]
pub fn session_view(input: &SessionViewInput<'_>) -> SessionView {
    SessionView {
        companion: None,
        protocol: None,
        pr: input.pr.cloned(),
        local_context: input.local_context.cloned(),
        files: create_file_rows_from_files(input.files, input.threads, input.worktree_status),
        tree: create_file_tree_from_paths(input.files.iter().map(|(file, _)| file.path.as_str())),
        viewed_count: input
            .files
            .iter()
            .filter(|(file, _)| file.viewed == ViewedState::Viewed)
            .count(),
        thread_count: count_code_threads(input.threads),
        draft_count: input
            .threads
            .iter()
            .flat_map(|thread| &thread.messages)
            .filter(|message| message.sync == Some(MessageSync::Draft))
            .count(),
        conversation_count: input
            .threads
            .iter()
            .filter(|thread| thread.anchor.kind == AnchorKind::Pr)
            .count(),
        local_unsent_count: input
            .threads
            .iter()
            .filter(|thread| crate::agent::is_thread_dispatchable(thread))
            .count(),
        queued_count: input.queued_count,
        sync: input.sync.clone(),
        worktree_status: input.worktree_status.clone(),
        collapsed_dirs: input.collapsed_directories.clone(),
    }
}

fn create_file_rows_from_files(
    files: &[(ChangedFile, bool)],
    threads: &[Thread],
    worktree_status: &WorktreeStatus,
) -> Vec<FileRow> {
    let modified_set: BTreeSet<&str> = worktree_status
        .modified_paths
        .iter()
        .map(String::as_str)
        .collect();
    files
        .iter()
        .map(|(file, is_local_only)| FileRow {
            path: file.path.clone(),
            additions: file.additions,
            deletions: file.deletions,
            viewed: file.viewed,
            threads: threads
                .iter()
                .filter(|thread| thread.anchor.file.as_deref() == Some(file.path.as_str()))
                .count(),
            is_modified: modified_set.contains(file.path.as_str()),
            local_threads: threads
                .iter()
                .filter(|thread| {
                    thread.origin == Origin::Local
                        && thread.anchor.file.as_deref() == Some(file.path.as_str())
                })
                .count(),
            is_local_only: *is_local_only,
            status: file.status,
            previous_path: file.previous_path.clone(),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use review_model::{AgentThreadState, Anchor, Message, MessageSync, Origin, ThreadState};

    use super::*;
    use crate::fakes::{changed_file, github_thread, sample_pr};

    fn create_conversation_thread(id: &str) -> Thread {
        Thread {
            category: None,
            severity: None,
            id: id.into(),
            origin: Origin::Github,
            anchor: Anchor::pr(),
            state: ThreadState::Open,
            outdated: false,
            messages: vec![Message::create_with_sync(
                &format!("{id}-c1"),
                "alice",
                "overall lgtm",
                "2026-11-20T00:00:00Z",
                Some(MessageSync::Published),
            )],
            agent: None,
            promoted_to: None,
        }
    }

    fn create_local_unsent_thread(id: &str, path: &str) -> Thread {
        let mut message = Message::create_with_sync(
            &format!("{id}-m1"),
            "alice",
            "check lifetime",
            "2026-11-21T00:00:00Z",
            None,
        );
        message.viewer_did_author = true;
        Thread {
            category: None,
            severity: None,
            id: id.into(),
            origin: Origin::Local,
            anchor: Anchor::line(path, 5),
            state: ThreadState::Open,
            outdated: false,
            messages: vec![message],
            agent: Some(AgentThreadState::Unsent),
            promoted_to: None,
        }
    }

    #[test]
    fn session_view_counts_code_threads_per_file_and_excludes_conversation_from_thread_count() {
        let files = [
            (changed_file("a.rs", ViewedState::Viewed), false),
            (changed_file("b.rs", ViewedState::Dismissed), false),
            (changed_file("c.rs", ViewedState::Unviewed), true),
        ];
        let threads = [
            github_thread("T1", "a.rs"),
            github_thread("T2", "a.rs"),
            github_thread("T3", "c.rs"),
            create_conversation_thread("IC_1"),
            create_local_unsent_thread("loc-1", "a.rs"),
        ];
        let pr = sample_pr();
        let sync = SyncState::Synced { at: 5 };
        let status = WorktreeStatus::default();
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: Some(&pr),
            local_context: None,
            files: &files,
            threads: &threads,
            sync: &sync,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        let thread_counts_by_file: Vec<(&str, usize)> = view
            .files
            .iter()
            .map(|row| (row.path.as_str(), row.threads))
            .collect();
        assert_eq!(
            thread_counts_by_file,
            [("a.rs", 3), ("b.rs", 0), ("c.rs", 1)]
        );
        assert!(!view.files[0].is_local_only);
        assert!(view.files[2].is_local_only);
        assert_eq!(view.thread_count, 4);
        assert_eq!(view.pr.map(|pull_request| pull_request.number), Some(7));
        assert_eq!(view.sync, SyncState::Synced { at: 5 });
    }

    #[test]
    fn session_view_counts_only_viewed_files_excluding_dismissed_and_unviewed() {
        let files = [
            (changed_file("a.rs", ViewedState::Viewed), false),
            (changed_file("b.rs", ViewedState::Dismissed), false),
            (changed_file("c.rs", ViewedState::Unviewed), true),
        ];
        let sync = SyncState::Synced { at: 5 };
        let status = WorktreeStatus::default();
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: None,
            local_context: None,
            files: &files,
            threads: &[],
            sync: &sync,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        assert_eq!(view.viewed_count, 1, "a dismissed file is not viewed");
    }

    #[test]
    fn session_view_tallies_draft_conversation_and_local_unsent_counts() {
        let mut draft_thread = github_thread("T3", "c.rs");
        draft_thread.messages[0].sync = Some(MessageSync::Draft);
        let threads = [
            draft_thread,
            create_conversation_thread("IC_1"),
            create_local_unsent_thread("loc-1", "a.rs"),
        ];
        let sync = SyncState::Synced { at: 5 };
        let status = WorktreeStatus::default();
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: None,
            local_context: None,
            files: &[],
            threads: &threads,
            sync: &sync,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        assert_eq!(view.conversation_count, 1);
        assert_eq!(view.draft_count, 1);
        assert_eq!(view.local_unsent_count, 1);
    }

    #[test]
    fn keeps_the_forge_file_order() {
        let files = [
            (changed_file("z.rs", ViewedState::Unviewed), false),
            (changed_file("a.rs", ViewedState::Unviewed), false),
        ];
        let status = WorktreeStatus::default();
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: None,
            local_context: None,
            files: &files,
            threads: &[],
            sync: &SyncState::Never,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        let paths: Vec<&str> = view.files.iter().map(|row| row.path.as_str()).collect();
        assert_eq!(paths, ["z.rs", "a.rs"]);
        assert!(view.pr.is_none());
    }

    #[test]
    fn session_view_marks_only_changed_files_present_in_modified_paths() {
        let files = [
            (changed_file("a.rs", ViewedState::Viewed), false),
            (changed_file("b.rs", ViewedState::Unviewed), false),
        ];
        let status = WorktreeStatus {
            is_dirty: true,
            ahead: 1,
            behind: 0,
            modified_paths: vec!["b.rs".into(), "untracked.rs".into()],
        };
        let pr = sample_pr();
        let sync = SyncState::Synced { at: 5 };
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: Some(&pr),
            local_context: None,
            files: &files,
            threads: &[],
            sync: &sync,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        assert_eq!(view.worktree_status, status);
        assert!(!view.files[0].is_modified);
        assert!(view.files[1].is_modified);
    }

    #[test]
    fn session_view_counts_all_local_threads_per_file_separately_from_github_threads() {
        let files = [
            (changed_file("a.rs", ViewedState::Viewed), false),
            (changed_file("b.rs", ViewedState::Unviewed), false),
        ];
        let mut resolved_local = create_local_unsent_thread("loc-3", "a.rs");
        resolved_local.state = ThreadState::Resolved;
        let threads = [
            github_thread("T1", "a.rs"),
            create_local_unsent_thread("loc-1", "a.rs"),
            resolved_local,
            create_local_unsent_thread("loc-2", "b.rs"),
        ];
        let pr = sample_pr();
        let sync = SyncState::Synced { at: 5 };
        let status = WorktreeStatus::default();
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: Some(&pr),
            local_context: None,
            files: &files,
            threads: &threads,
            sync: &sync,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        assert_eq!((view.files[0].threads, view.files[0].local_threads), (3, 2));
        assert_eq!((view.files[1].threads, view.files[1].local_threads), (1, 1));
    }

    #[test]
    fn session_view_carries_local_context_when_unlinked() {
        let context = review_model::LocalReviewContext {
            comparison: String::new(),
            scope_kind: None,
            branch: "feat/local".into(),
            base_ref: "develop".into(),
            base_sha: "base000".into(),
            repo: Some("octo/widgets".into()),
        };
        let files = [(changed_file("a.rs", ViewedState::Unviewed), true)];
        let status = WorktreeStatus::default();
        let collapsed = BTreeSet::new();
        let view = session_view(&SessionViewInput {
            pr: None,
            local_context: Some(&context),
            files: &files,
            threads: &[],
            sync: &SyncState::Never,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        assert!(view.pr.is_none());
        assert_eq!(view.local_context, Some(context));
    }

    #[test]
    fn session_view_copies_collapsed_dirs() {
        let collapsed = BTreeSet::from(["src".to_owned()]);
        let status = WorktreeStatus::default();
        let view = session_view(&SessionViewInput {
            pr: None,
            local_context: None,
            files: &[],
            threads: &[],
            sync: &SyncState::Never,
            queued_count: 0,
            worktree_status: &status,
            collapsed_directories: &collapsed,
        });
        assert_eq!(view.collapsed_dirs, collapsed);
    }
}
