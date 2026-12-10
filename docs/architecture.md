# Architecture

Ava Review (`ava-review.nvim`) is a pull-request review engine in Rust with a Neovim plugin on top.
The engine is frontend-neutral on purpose: Neovim is its first frontend, and
other frontends (a terminal UI, for reviewers who do not use Neovim) are meant
to reuse it. Extend this document as the shape changes.

## Layers

```
Neovim (lua/ava-review)  --JSON-RPC over stdio-->  ava-review serve (one per PR)
   ^  events                                     ^  ^ owns the session
   |                                             |  |
   +-- draws view models                         |  +-- Unix socket (agent CLI)
                                                 |
                                                 +--> gh (GitHub)
                                                 +--> git (the worktree)
                                                 +--> state files + rounds.jsonl
```

| Kind | Crates and paths | May depend on |
| --- | --- | --- |
| Generic engine | `crates/review-*` | std, small general-purpose crates, other `review-*` crates |
| Frontend TUI library | `crates/cli-tui` | std, `anyhow`, `crossterm` (never depended on by `crates/review-*`) |
| Composition root | `crates/ava-review` | `crates/review-*`, `crates/cli-tui` |
| Neovim adapter | `build.lua`, `lua/ava-review`, `plugin/ava-review.lua` | the protocol in `docs/protocol.md` |

**The dependency rule.** A generic crate never depends on Neovim, Lua, a
terminal UI library, or a frontend crate, directly or transitively.
`crates/cli-tui` is a reusable frontend-layer TUI crate that lives outside
`crates/review-*` specifically so `crossterm` and terminal rendering never leak
into the generic engine. `crates/ava-review/tests/dependency_rule.rs` enforces
this against `cargo metadata`: a `review-*` crate may not reach a known UI or
editor crate, or a workspace crate outside `review-*`, through its runtime
dependencies. Dev-dependencies are exempt. Generic crate names never contain
`nvim` or `ava-review`.

**Where logic goes.** If a decision would be the same in a terminal UI, it is
Rust in a generic crate. Lua manages windows, buffers and keys, and draws the
read models the engine returns.

## The generic crates

| Crate | Responsibility |
| --- | --- |
| `review-model` | Domain types (pull requests, changed files, threads, local/GitHub origin, anchors, messages, reactions, review events, mention candidates, submit previews, agent rounds/profiles/plans, forge owner/repo discovery) and read models (`SessionView` with its file tree and `WorktreeStatus`, `PushResult`, `HeadMoveOutcome`, `FileDiffView`, `StreamView`, `SuggestedEdit`, `ThreadPreview`, `Event`). Pure data. |
| `review-diff` | Line diffs (Histogram) and word diffs (Myers) between two texts through `similar`, suggestion extraction from local edits (`suggest.rs`), and the builders of `FileDiffView` and `StreamView` (with attached `ThreadPreview`s). Pure functions. |
| `review-core` | The ports (`Forge`, `ReviewStore`, `Workspace`, `Clock`), bundled as one `Ports` value a session opens on, structured auth classification (`auth.rs`: `ForgeAuthError`, `AUTH_EXIT_CODE = 3`), the `ReviewSession` facade (one module per use case under `session/`), pure viewed, comment, re-anchoring, and agent prompt/guide rules, and the presenter that builds `SessionView`. The `fakes` feature adds in-memory fakes, `create_fake_ports`, and the port contract tests. |
| `review-protocol` | Shared v1 types, strict guide validation, deterministic artifact paths, and pure thread and viewed mutations. It has no Git or filesystem dependency. |
| `review-store-fs` | Locked shared documents, read-only companion observations, private viewer envelopes, the PR lookup index, and legacy migration. |
| `review-forge-github` | The `Forge` adapter: `gh pr view`, `gh api graphql` (queries and mutations for viewed marks, pending reviews, review threads, PR comments, edits, deletions, resolution, reactions, and review submission), `gh api` REST immediate thread replies with pending-review GraphQL fallback, owner/repository discovery (`discovery.rs`), and structured `ForgeAuthError` classification, with a 30 second timeout per call. Adapted from dif. |
| `review-workspace-git` | Checks a PR out into a worktree: the default (`git worktree add` plus `gh pr checkout`) or a custom command that prints the path, plus on-demand managed repository clones under `$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>` (`cache.rs`) when checking out outside any local git repository. `GitWorkspace` is the `Workspace` adapter, opened at the worktree's root (`git rev-parse --show-toplevel`) so paths stay root-relative even when `serve` starts in a subdirectory: the merge base, `HEAD` and unlocked worktree dirty/ahead/behind status, a file at a commit (`git cat-file --batch`), a file on disk, renames (`git diff-index`), changed worktree files since base/commit, branch-safe `HEAD:refs/heads/<head_ref>` push, and auto-stash `--ff-only` fast-forward. Missing commits and pushes run unattended with a 90 second deadline. |
| `review-rpc` | The JSON-RPC protocol (`PROTOCOL_VERSION = 16`, including `-32001` `AUTH_REQUIRED`, multi-path `setViewed`, `syncFailed.{authRequired, isBackground}`, `synced.{isBackground, delta}`, `agentReplied`, `agentPrepassWritten`, file `status`/`previousPath`, `FileDiffView.isDeleted`, and `prepareAgentLaunch.fresh`), stdio server (including `refreshWorktree`, `serve --local`, and `streamProgress` notifications during `stream`), allowlisted Unix domain socket listener, and background poller that syncs and retries linked PR sessions (`sync_background`, `flush_queued_background`) while always watching worktree files and git status for re-anchoring and live refresh. |

### Inside the crates

The modules worth knowing before changing a crate. Test fixtures
(`test_support.rs`) are left out.

| Module | Responsibility |
| --- | --- |
| `review-model` `pr.rs`, `thread.rs`, `review.rs`, `forge.rs` | The pull request (with its base and head commits), changed files with viewed state, review threads (`Origin`, `Anchor`, `Message`, `MessageSync`, `ThreadPreview`, `promotedTo`), review metadata (`Reaction`, `ReactionContent`, `ReviewEvent`, `MentionCandidate`, `SubmitPreview`), and forge discovery records (`OwnerKind`, `ForgeOwner`, `ForgeRepo`) |
| `review-model` `agent.rs` | Local agent types: `AgentThreadState` (`unsent`, `sent`, `answered`), `AgentKind` (`claude`, `codex`), `AgentProfile`, `AgentLaunchPlan`, `AgentRoundKind` (`send`, `prepass`, `conflict`), `AgentRound`, `AgentDispatch`, `PrepassFinding`, and `LocalAnchorUpdate` |
| `review-model` `view.rs` | `SessionView` (`FileRow` with `isModified`, `localThreads`, and `isLocalOnly`, file tree, viewed/thread/draft/conversation/local-unsent/queue counts, sync state, `WorktreeStatus`), `PushResult`, `HeadMoveOutcome`, and the `Event`s (`Synced`, `SyncFailed`, `ViewedChanged`, `ThreadsChanged`, `FilesChanged`, `AgentRound`, `WorktreeStatusChanged`, `HeadMoved`) |
| `review-model` `diff.rs` | The diff read models: `FileDiffView` (with `threads`), `StreamView` (with `StreamRow::Thread` and per-line `threads`), `SuggestedEdit`, and `ViewMode` |
| `review-diff` `text.rs` | `FileText`: one side of a diff as missing, binary (a NUL in the first 8000 bytes, as git decides) or text split into lines without their endings |
| `review-diff` `lines.rs` | The line diff as blocks of equal and changed lines, with a 2 second deadline, and the pairing of a changed block's lines for word highlights |
| `review-diff` `words.rs` | The changed words inside a pair of lines, or none when fewer than half the tokens match |
| `review-diff` `overlay.rs` | `create_file_diff_view_from_texts` and `create_file_diff_view_with_threads`: added lines, removed blocks above them, and `ThreadPreview`s placed at `display_line` |
| `review-diff` `stream.rs` | `create_stream_view_from_inputs`: each file's header, unplaced/file `StreamRow::Thread` banners, then hunks with 3 lines of context (and line-attached `ThreadPreview`s) or a note, as unified or split rows |
| `review-diff` `suggest.rs` | `create_suggestion_from_edit`: diffs local edits around the cursor against `head_sha` to build a fenced GitHub `suggestion` block and `reverted_text` for only that hunk |
| `review-core` `auth.rs` | Structured `gh` auth-failure classification (`AUTH_EXIT_CODE = 3`, `ForgeAuthError`, `is_auth_error`, `is_gh_auth_failure_text`) shared across `review-forge-github`, `review-workspace-git`, `review-rpc`, and `ava-review` |
| `review-core` `ports.rs` | The port traits (`Forge`, `Workspace`, `ReviewStore`, `Clock`), `FastForwardOutcome`, `QueuedCommentOp`, `ForgeWriteError` (including `AuthRequired`), and what the store keeps (`SessionRecord` with socket/agent fields, `SyncRegistry`, `LocalStoreState`, `StoreSnapshot`) |
| `review-core` `session/mod.rs` | `ReviewSession`: opening on `Ports` in PR (`open`) or unlinked local worktree (`open_local`) mode via `SessionTarget::{Pr, Local}`, shared state (`pushed_head`, `last_worktree_status`, `pending_head_move_from`), and the event channel |
| `review-core` `session/link.rs` | Mid-session local-to-PR upgrade (`sync_or_link_local`): probes `current_branch_pr`, fetches snapshot before retargeting, merges preexisting PR state (renumbering colliding `loc-*` IDs and keeping live daemon/agent fields and authoritative local `VIEWED` state), pins forge repo, switches `SessionTarget::Pr`, runs `apply_pull` (promoting local `VIEWED` to GitHub), and calls `finalize_retarget()` |
| `review-core` `session/sync.rs` (with `session/sync/head_move.rs`) | `sync`: resend queued viewed marks, pull, reconcile concurrent edits and unflushed threads, replay queued comment ops, save, fast-forward and re-anchor non-conflicted local threads when `pr.head_sha` moves (`HeadMoved` before `Synced`, retaining `pending_head_move_from` to self-heal failed fast-forwards or saves on the next sync), and announce. A successful pull also runs `create_collapsed_dirs_after_pull`, expanding only the collapsed ancestor directories of a file that newly changes to `DISMISSED` on GitHub (leaving sibling subdirs and unchanged `DISMISSED`/`UNVIEWED` files collapsed, and pruning empty directories only once local files have been scanned) |
| `review-core` `session/push.rs` | `push`: ahead/behind/dirty guards, pushing `HEAD` to `head_ref`, `PushedHead` tracking so GitHub `headRefOid` propagation lag or post-push sync failure does not report spurious `ahead` commits, and returning `PushResult` |
| `review-core` `session/diffs.rs` | `file_diff`, `stream`, and `stream_with_progress` (invoking a pure Rust `(completed, total, path)` callback per file so `review-core` stays UI-free): the two sides of each diff, `BaseCache` keyed on `(base_sha, head_sha)` (merge base, renames, and base texts invalidated whenever `base_sha` or checked-out `HEAD` moves), and the 4 MiB size limit |
| `review-core` `session/viewed.rs` | `set_viewed`, `set_viewed_paths`, and `flush_queued`: single or batched multi-path marks validate atomically, batch linked PR updates via `Forge::set_viewed_many` while writing shared marks in `viewed.json`, save once, and announce one `viewedChanged` event |
| `review-core` `session/comments.rs` (with `session/comments/` `helpers.rs`, `helpers/optimistic.rs`, `queue/mod.rs`, `queue/prune.rs`, `reconcile.rs`, `replay.rs`) | GitHub comment creation, replies, edits, deletions, resolution, reactions, `retry_message`, origin-split anchor validation (`validate_github_anchor_file` blocking GitHub comments on local-only files until pushed vs `validate_local_anchor_file` allowing effective files), optimistic `tmp-*` IDs, FIFO queue replay, ID remapping (`id_map`), and `threadsChanged` announcements |
| `review-core` `session/local.rs` | Local-only threads (`loc-*`): creation (`origin = local`), local replies, edits, deletions, resolution, reactions, `agent_reply` (marks thread `answered` and enforces non-local refusal), and `promote_thread` (creates GitHub comment with snapshot stripped and links `promotedTo`, refusing local-only files until pushed) |
| `review-core` `session/local_files.rs` | Effective worktree file merging (`effective_files`, `refresh_local_files`), `local_viewed` persistence/dismissal/promotion/pruning (`dismiss_edited_local_viewed`, which also expands only the collapsed ancestor directories of newly dismissed local-only files via `create_collapsed_dirs_after_dismiss`, `promote_adopted_local_viewed`, `prune_stale_local_viewed`), rename anchor and `local_viewed` migration (`PathRename`, `rewrite_renamed_path`), and immediate `refresh_worktree` refresh |
| `review-core` `session/agent_loop.rs` | `prepare_agent_launch`, `prepare_agent_launch_fresh` (allocating distinct per-tab RFC 4122 v4 UUIDs without modifying `session.json`'s primary `agentSessionId`), `prepare_send`, `confirm_send` (`send`, `prepass`, and `conflict`), `prepare_prepass`, `prepare_conflict_resolution`, and `prepass_write` (round numbering, `rounds.jsonl` logging, rollback on store failure) |
| `review-core` `session/worktree_watch.rs` | `update_local_anchors` (from editor extmarks) and `poll_worktree_files` (file digest change detection, `FilesChanged` emission, automatic local thread re-anchoring, and `WorktreeStatusChanged` emission when git dirty/ahead/behind status changes) |
| `review-core` `session/submit.rs` | `anchored_lines`, `suggest_from_edit`, `submit_preview`, and `submit_review` (blocking self-approval and queued/failed comments) |
| `review-core` `comments.rs` | Pure comment transitions: `remap_queued_ops`, `record_agreed_bodies`, `reconcile_concurrent_edits`, `merge_unflushed_threads`, `toggle_reaction_in_list`, `create_submit_preview_from_threads`, `count_code_threads` |
| `review-core` `reanchor.rs` | Pure local anchor utilities: `extract_snapshot_from_text`, `reanchor_thread_in_text`, `normalize_line_bounds`, `apply_anchor_update`, `validate_safe_relative_path`, `normalize_prepass_anchor` |
| `review-core` `agent.rs` | Pure agent helpers: `is_thread_dispatchable`, `select_dispatchable_threads`, `build_send_prompt_from_threads`, `build_prepass_prompt_from_pr`, `build_conflict_prompt_from_paths`, deterministic RFC 4122 v4 UUID generation, `AgentKind`/`AgentProfile` helpers |
| `review-core` `guide.rs` | `build_agent_guide`: the agent contract printed by `ava-review guide` |
| `review-core` `sync_delta.rs` | Pure remote-change delta computation (`create_sync_delta_from_snapshots`) comparing pre- and post-pull PR files and GitHub threads while filtering out locally originated actions (`id_map` optimistic comments, own viewed marks, and own pushes) |
| `review-core` `viewed.rs` | Pure viewed rules: what a mark means, a queued mark winning over a pull or a stale save, and dropping marks for files no longer changed |
| `review-core` `tree.rs` | Pure: the changed paths as `TreeRow`s, directories first, a directory holding only one directory joined to it |
| `review-core` `presenter.rs` | `session_view`: the `SessionView` (including `is_modified` and `local_threads` per file, `local_unsent_count`, and `worktree_status`) every frontend draws |
| `review-core` `fakes.rs` (with `fakes/workspace.rs`, `fakes/comments.rs`), `contract.rs` | The `fakes` feature: in-memory fakes of every port, `create_fake_ports`, and the contract every `ReviewStore` adapter passes |
| `review-store-fs` `canonical/`, `private/`, `legacy/`, `atomic.rs` | Typed locked deltas and copy-merge, viewer-private persistence, inactive legacy archive and import, and atomic file replacement |
| `review-forge-github` `gh.rs`, `pr.rs`, `graphql.rs` (with `graphql/documents.rs`), `discovery.rs`, `mutations.rs` (with `mutations/documents.rs`) | Running `gh` with a timeout and wrapping unauthenticated failures as `ForgeAuthError`, reading `gh pr view` (including `current_branch_pr` auto-detection and dynamic `pin_repo`), paginated viewer/org and repository discovery (`list_owners`, `list_repos`), GraphQL queries/mutations (threads, PR comments, pending reviews, mentions, reactions, review submission), REST immediate replies with 422 GraphQL fallback, and transient vs rejected vs `AuthRequired` error classification |
| `review-workspace-git` `checkout.rs`, `default_checkout.rs`, `cache.rs`, `custom.rs`, `repo.rs`, `remote_url.rs`, `local_ref.rs`, `worktree_reuse.rs` | Checking a pull request out (reusing an already checked-out worktree via `git worktree list --porcelain` and `session.json` before invoking default or custom checkout), on-demand managed clones under `$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>` (`ensure_managed_clone`) for out-of-repo checkouts, parsing GitHub remote URLs, finding the main checkout, and inspecting the current worktree (`inspect_local_worktree`, `find_default_base_branch`, `validate_git_ref`, `read_current_branch`) |
| `review-workspace-git` `workspace.rs` | `GitWorkspace`, the `Workspace` adapter (`merge_base`, `head_commit`, `file_at`, `file_on_disk`, `renames`, `list_changed_files_since`, `worktree_status`, `push_head`, and `fast_forward_to`) |
| `review-workspace-git` `status.rs` | Unlocked (`GIT_OPTIONAL_LOCKS=0`) `read_head_commit` and `read_worktree_status` (`git status --porcelain=v1 -z --untracked-files=all` plus `git rev-list --left-right --count` against the remote PR head or `@{upstream}`) |
| `review-workspace-git` `push.rs` | Branch-safe `push_head_to_pr_branch`: validates `head_ref`, resolves `branch.<local>.pushRemote`/`remote` (or `origin`), rejects mismatched `branch.<local>.merge` targets, and pushes `HEAD:refs/heads/<head_ref>` unattended |
| `review-workspace-git` `fast_forward/mod.rs`, `fast_forward/stash.rs` | `fast_forward_worktree`: ancestry and active git sequencer/rebase/merge/bisect checks, nonce-pinned auto-stash (`git stash push --include-untracked` matched by parent SHA and `[pid-seq]` marker), `git merge --ff-only --no-overwrite-ignore`, and SHA-pinned `git stash apply <stash_sha>` restore with conflict/untracked-collision detection |
| `review-workspace-git` `worktree_path.rs` | Reading a file the pull request names without leaving the worktree |
| `review-workspace-git` `git_output.rs` | Pure guards for what reaches git (commit ids, batch requests) and readers of its output (`cat-file --batch`, renames, NUL-delimited porcelain/diff paths) |
| `review-workspace-git` `process.rs` | Running git (`run`, unlocked `run_bytes_unlocked`), gh and custom commands, optionally with input on stdin, with git's repository variables cleared |
| `review-workspace-git` `unattended.rs` | Running a command nobody watches (base/head fetches and `git push`): no prompts, a deadline, a process group when there is a terminal, and a bounded wait for its output |
| `review-rpc` `protocol.rs` | The wire format, `RpcError::AUTH_REQUIRED` (`-32001`), and the protocol version (`PROTOCOL_VERSION = 16`) |
| `review-rpc` `params.rs` | Reading request params (`path`, `paths`, `viewed`, `mode`, `anchor`, `origin`, `content`, `agent`, `kind`, `round`, `findings`, `updates`, `renames`, etc.); a missing or mistyped one is an invalid-params error |
| `review-rpc` `socket.rs`, `socket/io.rs` | Unix domain socket listener with `0600` permissions, 64-client cap, bounded 1 MiB framing, and method allowlist (`snapshot`, `threads`, `agentReply`, `prepassWrite`) |
| `review-rpc` `server.rs`, `server/comments.rs`, `server/agent.rs`, `server/ticker.rs` | Routing requests to the session (including `push`, `refreshWorktree`, comment, suggestion, review submission, agent launch/dispatch, pre-pass, conflict resolution, and anchor update methods), handling `stream` via `ReviewSession::stream_with_progress` to write `streamProgress` JSON-RPC notifications directly to stdio per file before the `stream` response arrives, writing events immediately to stdio, and the poller (`get_poll_step_from_elapsed` + 2 second worktree file and git status watch) |

## Patterns

- **Ports and adapters.** The engine reaches the outside world only through
  traits in `review_core::ports`. The store adapter passes the shared contract
  test for its port (`review_core::contract`).
- **Facade.** Frontends talk only to `ReviewSession`.
- **Command/query split.** `sync`, `push`, `set_viewed`, comment/local mutations,
  agent launch/confirm/reply/prepass, anchor updates, and `submit_review`
  change state; `view`, `threads`, `mentions`, `anchored_lines`,
  `submit_preview`, `file_diff`, and `stream` read it. The RPC methods follow
  the same split.
- **Observer.** `ReviewSession::subscribe` returns a channel of `Event`s; the
  RPC server forwards them as `event` notifications to stdio even when triggered
  by a Unix socket client or the background worktree watcher.
- **Presenter.** `review_core::session_view` builds the `SessionView` every
  frontend draws, file tree included; `review-diff` builds `FileDiffView`
  (one file) and `StreamView` (every file, laid out unified or split).
- **Composition root.** Only `crates/ava-review` builds real adapters, into
  the `Ports` that `ReviewSession::open` takes.

## Process model

`:AvaReview open <n>` immediately opens a PR tab showing the 4-stage loading view
(`ava-review.views.loading`) and runs `ava-review checkout --pr <n>` in Neovim's
current directory, streaming checkout stderr into stage 1 while `checkout`
prints the worktree as JSON on stdout (closing the tab mid-checkout cancels the
pending process). A pull request URL adds `--repo <owner/name>`: `checkout`
resolves the number in the current directory's repository, so it refuses, before
creating any worktree, a pull request from a different repository than the URL
names. Once checkout finishes, the plugin sets the tab's directory to the
worktree, opens the panel, starts `ava-review serve --pr <n> --repo <owner/name>`
(stage 2), runs the `initialize` handshake (which checks both `protocolVersion`
and release `version`), asks for a `snapshot` (what was saved last) and a `sync`
(stage 3), and streams per-file `streamProgress` percentages (stage 4) until the
first stream draws and replaces the loading buffer.

The server reads requests on stdin, writes responses and notifications on
stdout, binds an allowlisted Unix domain socket (recorded in `session.json`),
and syncs with GitHub in the background every 60 seconds (`--poll`). Between
syncs the poller wakes every 20 seconds to retry queued viewed marks or comment
ops (`get_poll_step_from_elapsed`), and wakes every 2 seconds to check
worktree files and git status (`poll_worktree_files`) for disk edits, local
thread re-anchoring, and dirty/ahead/behind changes. A sync failure keeps the
last view and is announced as an event.
The reader loop, Unix socket client handlers, and poller share one
`Mutex<ReviewSession>`. Requests handled over the Unix socket (`agentReply`,
`prepassWrite`) flush the events they emit straight to stdout so Neovim redraws
immediately. On `shutdown` or end of input the server stops the socket and
poller, clears `socket` from `session.json`, writes any event still pending,
and only then answers `shutdown`.

### Checkout

The default checkout puts PR `n` at `<repo>-worktrees/pr-<n>` beside the main
checkout: `git worktree add --detach`, then `gh pr checkout <n> -b pr-<n>`
inside it. When `ava-review checkout --pr <n> --repo <owner/name>` runs outside
any local git repository, `ensure_managed_clone` clones `<owner>/<repo>` once
on demand into `$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>` (default
`~/.cache/ava-review/repos/<owner>/<repo>`) using `gh repo clone` and reuses that
managed clone as the main checkout (putting PR worktrees beside it at
`$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>-worktrees/pr-<n>`). If that worktree
path already exists, it is reused only when it is a worktree of this repository
on branch `pr-<n>`. Anything else there is an error and is never removed,
because it may hold work git cannot see. The only forced removal is of a
worktree the same call just created, when `gh pr checkout` fails in it. A
custom `worktree_cmd` (`{n}` is the number) replaces all of this: it must print
an existing directory as its last line.

### Session lifecycle in the plugin

Multiple tabs can view the same pull request or local worktree review by
sharing one `ReviewCore` (`ava-review.session.core`) and one `ava-review serve` engine
process while each tab keeps its own `TabSession` facade in `session.by_tab[tab]`
(with distinct per-tab `buf_key` suffixes such as `<pr>-tab<tab>`). Running
`:tabnew` (or `:tabedit` / `:tab split`) inside any panel of a ready review tab
is intercepted by `ava-review.session.clone` (`TabLeave` / `TabNew` / `TabEnter` /
`TabNewEntered`, bypassed for internal Ava Review tab opens and `<C-w>T` agent
breakouts) and duplicates the source tab's visual state (diff sidebar, manual
panel/agent widths, `u` filter, editor window tree, and open coding-agent
panel), except the duplicated agent panel launches a fresh agent session via
`prepareAgentLaunch { fresh = true }` on the shared `AVA_REVIEW_SOCKET`. Review state
(viewed/dismissed marks, collapsed directories, local and GitHub comments,
worktree status, and sync events) fans out across all sibling tabs of the
`ReviewCore` with single-shot notifications, while open files, editor splits,
manual panel widths, sidebar `u` filtering, and agent terminals remain
tab-specific. `:AvaReview open` and `:AvaReview local` keep the current tab when it already
belongs to that review, or switch to an existing tab of that review from outside.
Intentional closes (`:AvaReview close`, `:tabclose`) detach only the closed tab (and
stop that tab's agent terminal job); the shared engine shuts down only when the
last tab for that `ReviewCore` closes, or on startup failure before `ready`.
Once `ready` is reached, an unexpected engine exit is handled by
`ava-review.session.crash`: it appends the exit code and stderr to
`stdpath("state")/ava-review/engine-pr-<n>.log` (`0600`), restarts the shared engine
once from the persisted `$XDG_STATE_HOME/ava-review` files, and on a second crash (or
failed restart handshake) transitions all sibling tabs into `[read-only]` mode
while preserving open buffers and compose drafts. A session is registered only
once its panel and engine are up. `rpc.start` returns `nil, err` rather than
raising when the engine cannot be started.

### Diffs

A diff compares the merge base of the pull request's base commit
(`baseRefOid`) and the checked-out `HEAD` with the file on disk, so local edits
show as part of the change once saved. The session finds the merge base once
per `(baseSha, HEAD)` pair (fetching the base commit from `origin` when the
repository lacks it, and invalidating the cache whenever `baseSha` or
checked-out `HEAD` moves) and caches it with the renames since it and every base
text it has read. A renamed file is compared with its old name. A side over 4 MiB is not
diffed. Paths come from GitHub's file list, so they are untrusted: the session
serves diffs only for files in that list, and `GitWorkspace` refuses absolute
paths, `..`, `.git` and directory symlinks out of the worktree, reads a
symlink as its target's path instead of following it, and accepts only full
hex commit ids (see `docs/decisions.md`).

The engine computes the unified overlay and the stream. The split view of a
single file is Neovim's own `diff` mode against the engine's base text.

### Viewed marks and comment operations

`setViewed` changes the mark at once and sends it to GitHub at once. A mark
GitHub refuses stands, is saved in `github.json`, and is counted in the view's
`queuedCount`. Every sync first resends the viewed queue (stopping at the first
failure), pulls, reconciles concurrent comment edits and unflushed threads,
replays `queuedOps` in FIFO order, drops queued marks for files the pull
request no longer changes, and lets the rest win over what it pulled; while the
server polls, `flush_queued` also resends both queues every 20 seconds between
syncs. Every `setViewed`, and every retry that gets a queued mark through, is
announced with `viewedChanged`; every comment write or background retry that
progresses `queuedOps` announces `threadsChanged`. GitHub stays the authority:
when a push changes a viewed file, the next sync reports it `DISMISSED`.

For comments, transient forge failures queue the operation in `queuedOps` with
optimistic `tmp-*` ids (`nextTempId`, resolved later via `idMap`), while
validation rejections on `comment`, `reply`, or `editMessage` mark the message
`failed` with `syncError` so the reviewer can edit, retry (`retryMessage`), or
delete it without blocking subsequent queued operations. `agreedBodies` records
the last forge-confirmed body per message so an offline edit whose remote body
changed on GitHub preserves the local edit in `recoverableBody` instead of
overwriting the remote edit.

Local threads (`origin = "local"`, `loc-*` ids) live exclusively in
`threads.json` and reach GitHub only when explicitly promoted with
`promoteThread` (which strips the anchored snapshot before creating the GitHub
comment and records `promotedTo`). Local `RIGHT`-side `line` and `range`
anchors track live buffer edits via extmarks (`BufWritePost` ->
`updateLocalAnchors`) and background disk edits (`poll_worktree_files`),
re-anchoring against surrounding snapshot text or marking `outdated` when
removed.

## State on disk

The engine and shared review skills address the same XDG directory at
`$XDG_STATE_HOME/ava-review/<repo-key>/<branch-key>/<scope-key>/`, with
`$HOME/.local/state` as the fallback for an unset or relative state home.
The repo key is the lowercased origin owner/repo or a local key derived from
the canonical Git common directory. The checkout's branch and the explicit
comparison determine the remaining keys. `ava-review state-path --comparison`
resolves from Git. A linked review also records a private PR lookup so
`state-path --pr <number> --repo <owner/name>` can find its directory later.

| File | Holds |
| --- | --- |
| `threads.json` | Version 1 local threads and messages with stable IDs, canonical anchors, categories, and roles |
| `viewed.json` | Version 1 per-path state, disk content hash, update time, and source |
| `guide.json`, `guide.md`, `summary.md`, `test-plan.md`, `walkthrough.md` | Companion files prepared by `review-prep` and read by the viewer |
| `pdfs/<branch-slug>--<scope-slug>-walkthrough.pdf` | Compact walkthrough for the exact pinned review |
| `.ava-review/session.json` | Daemon PID and socket, agent session, pinned identity, and last PR metadata |
| `.ava-review/github.json` | Cached GitHub threads, pending review, queued comment and viewed operations, and dismissal holds |
| `.ava-review/files.json` | Cached diff statistics and rename paths |
| `.ava-review/threads-meta.json` | Promotions, dispatch witnesses, reactions, and the next round |
| `.ava-review/ui.json` | Collapsed sidebar directories |
| `.ava-review/rounds.jsonl` | Delivered agent rounds |
| `.ava-review/s.sock` | Local Unix socket when its path fits; long paths and pending PRs use a private temporary directory |

Each shared file has its own lock. The filesystem adapter acquires the lock
exclusively, reloads and validates the latest document, applies a typed delta,
and fsyncs and renames a private temporary file. Directories use mode `0700`,
files use `0600`, and lock acquisition retries for up to five seconds with
stale eviction at 30 seconds. The daemon checks shared-file fingerprints every
500 ms and reports changed bytes without rewriting them. Corrupt or newer
documents keep their bytes and surface a persistent warning. The 2 s worktree
tick handles worktree changes and the linked retry tick sends queued GitHub
mutations.

The same 500 ms tick asks the session's read-only `CompanionStore` to observe
the six fixed companion paths. The filesystem adapter checks metadata, reads
changed UTF-8 text up to 1 MiB, and observes the exact PDF through metadata.
Its Unix-only direct `libc` dependency uses the version already in the lockfile
for safe `OpenOptionsExt` flags. No-follow and nonblocking opens keep a
concurrent symlink or FIFO replacement from redirecting a read or stalling
the tick. The adapter verifies the open regular-file descriptor and compares
the PDF parent before and after observing the leaf. Transient text IO errors
can recover on the next tick without a write from the producer.

`review-core` validates the structured guide for the pinned comparison and
joins it to the effective files, viewed marks, and open local and PR threads
when building `SessionView`. Lua paints the guide and Markdown into per-tab
scratch buffers, refreshes them on companion or review events, and passes the
engine's exact PDF path to `vim.ui.open` on request.

Checkout or PR base identity drift pauses shared writes and skill dispatch.
Explicit retargeting copies and merges the shared state while preserving the
source, carries viewer state, and keeps the live socket discoverable. Legacy
per-PR and per-worktree directories are archived under the affected bucket's
`.ava-review/legacy/` before first import.

## Frontend TUI crate (`crates/cli-tui`)

`crates/cli-tui` is a reusable frontend-layer schema-to-TUI crate kept outside
`crates/review-*` so generic engine crates stay UI-free.

| Module | Responsibility |
| --- | --- |
| `cli-tui` `schema/` (`mod.rs`, `validate.rs`, `active.rs`) | Pure declarative schema types (`CommandSpec`, `StepSpec`, `StepKind`, `SelectOption`, `WhenPredicate`), schema validation (`validate_command_specs`), active-step resolution (`get_active_steps_from_command`), and abandoned-branch pruning (`prune_inactive_answers`) |
| `cli-tui` `state/` (`mod.rs`, `fuzzy.rs`, `palette.rs`, `text_edit.rs`, `wizard/mod.rs`, `wizard/input.rs`) | Pure state machines for the live fuzzy-filterable top-level Command Palette (`Ctrl+j`/`Ctrl+k`/`Ctrl+u`), UTF-8 single-line text editing (`text_edit.rs`), and Neovim-conventional Normal-vs-Insert discriminant-first steppers (zero terminal I/O) |
| `cli-tui` `render/` (`mod.rs`, `text.rs`, `wizard.rs`) | Pure ANSI frame builders (`render_palette`, `render_wizard`) with the live filter prompt line, human-readable labels paired with `[<id>]`, hover-only dim helper text, step headers, and footer hints |
| `cli-tui` `runner/` (`mod.rs`, `keys.rs`, `terminal.rs`) | Thin `crossterm` terminal shell: strict `is_interactive_terminal()` TTY gating (stdin + stderr), RAII `RawModeGuard` cleanup on exit/cancel/error, and stderr rendering so stdout stays pure data |

## The binary

`crates/ava-review` keeps the scaffold's library-plus-thin-binary shape:
`src/main.rs` parses, opens the interactive Command Palette (`cli-tui`) when
invoked bare on a TTY (or prints help to stderr with exit code `2` without a
TTY), launches a command's stepper when invoked on a TTY with missing required
inputs, calls `commands::run_command`, and turns any error into a stderr line
with exit code `3` when `is_auth_error` detects missing/expired `gh`
authentication or exit code `1` otherwise. Its subcommands are `checkout`,
`local`, `prs`, `owners`, `repos`, `serve`, `state-path`, `guide`, `threads`,
`reply`, and `prepass-write`:

- `owners` (`crates/ava-review/src/commands/owners.rs`) lists the authenticated
  viewer followed by their GitHub organizations as a JSON array, backing the
  non-repo owner picker.
- `repos` (`crates/ava-review/src/commands/repos.rs`) lists repositories for an
  owner (or the authenticated viewer when `--owner` is omitted) as a JSON array
  (`--owner`, `--limit`), backing the non-repo repository picker.
- `prs` (`crates/ava-review/src/commands/prs.rs`) lists open pull requests in a
  repository as a JSON array (`--repo`, `--limit`), backing both scripting and
  interactive open-PR pickers.
- `crates/ava-review/src/tui_schema/` (`mod.rs`, `specs.rs`, `steps.rs`,
  `prefill.rs`, `convert.rs`, `tests/`) declares a `CommandSpec` for every
  `Command` variant in `cli.rs` with discriminant-first steps, smart defaults,
  and typed answer-to-`Command` conversions.
- `prompt.rs` handles line-prompt fallback and non-TTY flag errors, and
  `theme.rs` holds the semantic colors.
- `serve` takes only flags when driven non-interactively because its stdin is
  the protocol. `threads`, `reply`, and `prepass-write` connect to the running
  daemon over its Unix domain socket (`--socket`, `$AVA_REVIEW_SOCKET`, or
  `session.json`) and fall back to reading or locking (`threads.lock`) the store
  on disk when no daemon is running.

## The Neovim plugin

| Module | Responsibility |
| --- | --- |
| `build.lua` | Root `lazy.nvim` build hook: prepends the checkout's `lua/` search path, clears cached `ava-review.build` and `ava-review.binary` entries in `package.loaded` on `:Lazy update`, and delegates to `ava-review.build` without changing Neovim's global working directory |
| `plugin/ava-review.lua` | Defines `:AvaReview` (with range support), the `<Plug>(ava-review-*)` mappings (including `<Plug>(ava-review-palette)`, `<Plug>(ava-review-pr-comment)`, `<Plug>(ava-review-comment-mode)`, `<Plug>(ava-review-send-agent)`, `<Plug>(ava-review-submit-review)`, Normal/Visual `<Plug>(ava-review-toggle-agent)`, `<Plug>(ava-review-toggle-panel)`, `<Plug>(ava-review-panel-open-tab)`, `<Plug>(ava-review-panel-open-vsplit)`, `<Plug>(ava-review-panel-open-split)`, and `<Plug>(ava-review-reset-layout)`), the default `<leader>a` normal-mode shortcut for bare `:AvaReview`, the default `<leader>A` normal- and visual-mode shortcut for the coding agent panel and code-range insertion, and the default tab-aware non-recursive `<C-w>=` normal-mode mapping |
| `ava-review` | Release `VERSION`, config (including optional `binary` override, `agent`, `claude_cmd`, `claude_model`, `claude_effort`, `codex_cmd`, `agent_queue_messages`, `agent_direction`, `agent_width`, `agent_load_toggleterm`, and `keys` with global `palette = "<leader>a"`, `toggle_agent = "<leader>A"`, and `reset_layout = "<C-w>="` plus review-wide `send_agent = "gS"`, `submit_review = "gs"`, `pr_comment = "gp"`, `comment_mode = "gm"`, `toggle_panel = "gP"`), `binary_path()`, highlight registration via `ava-review.highlights`, lazy `require("ava-review").statusline()` (`""` without loading `ava-review.session` until a review opens), argument parsing, schema-derived subcommand and direct-argument completion (`toggle`, `comment`, `comment-mode`, `agent`), command-alias resolution before dispatch (`review` for `open`, `self` for `local`), bare `:AvaReview` Command Palette, `:AvaReview keys`, and `:AvaReview open` PR picker dispatch (plus `:AvaReview <n|#n|URL>` shorthand for `:AvaReview open`), global (`bind_global_keys`), session (`bind_session_keys`), and buffer (`bind_buffer_keys`) keybinding, and `<Plug>(ava-review-*)` action dispatch |
| `ava-review.keymaps` (`lua/ava-review/keymaps.lua`) | Global (`bind_global_keys`), review-session (`bind_session_keys`), diff-buffer (`bind_buffer_keys`), and tab-aware non-changed worktree (`bind_tab_aware_*`) keybinding helpers wiring configured `ava-review.config.keys` to `<Plug>(ava-review-*)` mappings and the tab-aware `reset_layout` mapping; plugin defaults follow the binding four-tier shortcut convention in `AGENTS.md` and [`decisions.md`](decisions.md#four-tier-neovim-shortcut-convention) |
| `ava-review.highlights` (`lua/ava-review/highlights/`: `init.lua`, `contrast.lua`, `cards.lua`) | Defines semantic `AvaReview*` highlight links (`default = true`), computes soft background-only diff tints (`AvaReviewDiffAdd`, `AvaReviewDiffAddText`, `AvaReviewDiffDelete`, `AvaReviewDiffDeleteText`) blended from `Normal.bg` (with dark/light presets when `Normal.bg` is nil) paired with curated chromatic xterm-256 `ctermbg` palettes for 256-color terminals without `termguicolors` (such as Termius on iPad), and lazily derives hue-locked OKLCH contrast-adjusted foreground companion groups (`AvaReviewDiffAddFg_*`, `AvaReviewDiffDeleteFg_*`) with matching `ctermfg` (`rgb_to_cterm256`) and a same-hue guard, automatically refreshed (or relinked on fg loss) on `ColorScheme` without overwriting user overrides. `brighten_background` moves OKLab lightness a fraction of the way toward white, and `increase_contrast` raises a foreground's WCAG contrast by a fraction against a background while locking OKLab hue (with optional `min_ratio` WCAG floor and `min_chroma_retention` to keep chromatic tokens from bleaching into white once readability is met). It also defines the conversation card groups (`AvaReviewCommentCard` -> `NormalFloat`, `AvaReviewCommentReplyCard` -> `AvaReviewCommentCard`, `AvaReviewCommentRail` -> `DiagnosticInfo`, `AvaReviewCommentReplyRail` -> `DiagnosticOk`), and `cards.lua` derives the `statuscolumn` groups `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` (rail foreground on card background) and the background-only card line groups `AvaReviewCommentCardLine` and `AvaReviewCommentReplyCardLine` (the card background alone, since a `line_hl_group`'s foreground would cover the header's author and date colors and Markdown colors) on every `define_highlights`, so they follow the source groups and are not user-overridable: cards are restyled through the four source groups `AvaReviewCommentCard`, `AvaReviewCommentReplyCard`, `AvaReviewCommentRail`, and `AvaReviewCommentReplyRail` |
| `ava-review.commands.schema` (`lua/ava-review/commands/schema/`: `init.lua`, `open.lua`, `comment.lua`, `predicates.lua`) | Declarative schema for all 21 `:AvaReview` subcommands (including `comment-mode`, `panel`, `reset-layout`, `pr-comment`, `keys`, and conditional `"Full Branch Diff"` `[stream]` hidden via `predicates.is_stream_executable` when already visible or read-only; human-readable labels paired with `[<id>]`, concise helper text, smart defaults, runtime executability `when` predicates for commands and comment scope options, discriminant-first steps including the async open-PR picker backed by `ava-review prs`, and single-step argument completion). `COMMAND_ALIASES` maps extra typed names onto those ids (`full` to `stream`, `review` to `open`, `self` to `local`). Aliases resolve before dispatch and stay out of the palette and completion |
| `ava-review.tui.context` (`lua/ava-review/tui/context.lua`) | Captures the current tab's session, pending-checkout, read-only, linked-PR, cached-conversation, unsent-local-comment, active `comment_mode`, review or standalone agent state, stream-visibility (`is_stream_visible`), and cursor-view state for Command Palette filtering and stepper smart defaults |
| `ava-review.tui.schema` (`lua/ava-review/tui/schema.lua`) | Pure declarative command/step schema validation (`select`, `async_select`, `toggle`, `text`, plus command and option `when` predicates), executable-command and select-option filtering (`is_command_executable`, `get_active_commands`, `get_active_options_from_step`), step `when` predicate resolution (`get_active_steps_from_command`), default resolution, and abandoned-branch pruning |
| `ava-review.tui.fuzzy` (`lua/ava-review/tui/fuzzy.lua`) | Pure deterministic subsequence fuzzy matcher scoring command `label` and `[id]` (with exact-id, prefix, word-boundary, and consecutive bonuses) for live Command Palette filtering |
| `ava-review.tui.render` (`lua/ava-review/tui/render.lua`) | Pure layout builder for the floating Command Palette and steppers: filters palette commands to executable items only, draws human-readable labels (unselected in normal text, selected in `AvaReviewTitle`), `[<id>]` badges, indented dim hover-only helper text underneath the selected row, `(no matching commands)` empty-filter state, step progress headers, and footer key hints |
| `ava-review.tui.wizard` (`lua/ava-review/tui/wizard/`: `init.lua`, `window.lua`, `palette.lua`, `step_menu.lua`, `step_text.lua`) | Stacked two-window filterable Command Palette (1-line Insert-mode prompt on top + read-only scrollable results below, with live fuzzy filtering, `<C-j>`/`<C-k>` movement, `<C-u>` full-line clear, `<C-c>` immediate close from Insert or Normal mode, and `<Esc>` to Normal mode before close) and multi-step wizard modal controller implementing executable-only palette filtering on open, select-option `when` filtering, centered rounded floating windows, viewport geometry clamping, extmark painting, Normal-mode stepper controls, Insert-mode text-step controls, async option loading, and step-back/return-to-palette navigation |
| `ava-review.binary` (`lua/ava-review/binary.lua`) | Resolves the plugin checkout root, the bundled `target/release/ava-review` binary path (`.exe` on Windows), `config.binary` overrides, and `:AvaReview agent` terminal `PATH` prepending (`create_agent_env_from_session`) |
| `ava-review.build` (`lua/ava-review/build.lua`) | Finds `cargo` across `PATH`, `$CARGO_HOME/bin`, and `~/.cargo/bin`, yields build progress only inside `lazy.nvim`'s `lazy.async` coroutine, compiles `target/release/ava-review` in the plugin root via `vim.system`, and verifies the resulting executable |
| `ava-review.health` (`lua/ava-review/health.lua`) | `:checkhealth ava-review` diagnostics checking Neovim `>= 0.11`, the bundled or configured `ava-review` binary and version lockstep against `ava-review.VERSION`, `git`, `gh` (including `gh auth status`), and `cargo` |
| `ava-review.auth` (`lua/ava-review/auth/`: `init.lua`, `modal.lua`, `terminal.lua`) | Global single-flight `gh` authentication recovery across all CLI (`exit code 3`), JSON-RPC (`-32001`), and `syncFailed` (`authRequired = true`) auth failures: shows a keyboard-selectable and mouse-clickable (`<LeftMouse>`) floating modal, runs `gh auth login` in a floating terminal, verifies via `gh auth status`, and automatically resumes queued callers (or re-prompts on failure and notifies callers on cancel) |
| `ava-review.repo_picker` (`lua/ava-review/repo_picker.lua`) | Non-git-repository detection (`is_git_repo` via synchronous upward `.git` lookup) and pre-palette GitHub discovery flow: lists viewer + organizations via `ava-review owners` (skipping the owner step when the viewer has zero orgs), lists repositories via `ava-review repos`, integrates with `ava-review.auth`, and opens the scoped Command Palette or `:AvaReview open` PR picker with `h`/`<Left>`/`<S-Tab>` back-navigation to switch repositories |
| `ava-review.notify` (`lua/ava-review/notify/`: `init.lua`, `layout.lua`, `window.lua`) | `ava-review`-owned non-focusable top-right floating toast stack with semantic color-coded borders (`AvaReviewNotifyError*` red, `AvaReviewNotifySuccess*` green, `AvaReviewNotifyInfo*` blue, `AvaReviewNotifyWarn*` amber, `AvaReviewNotifyProgress*` blue spinner), downward stacking/reflow, max-6 eviction, delayed-open support (`delay_ms`), and in-place spinner-to-result transitions |
| `ava-review.rpc` | JSON-RPC client over `jobstart` (`M.PROTOCOL_VERSION = 16`, `M.ERROR_AUTH_REQUIRED = -32001`) |
| `ava-review.session` (`lua/ava-review/session/`: `init.lua`, `core.lua`, `buf_key.lua`, `clone/`, `request.lua`, `open.lua`, `open_local.lua`, `commands.lua`, `comments.lua`, `events.lua`, `crash.lua`) | Shared `ReviewCore` + per-tab `TabSession` review lifecycle: open-PR listing via `ava-review prs`, immediate loading tab with cancelable checkout and streamed stderr (`open.lua`, keyed by `repo#number` and using collision-safe `buf_key.lua` suffixes `<number>-tab<tab>` for sibling tabs and `<repo>-<number>` for cross-repo collisions), local worktree review startup (`open_local.lua`), automatic `:tabnew` review layout cloning (`clone/`: `init.lua`, `snapshot.lua`, `editor.lua`), single shared engine process per review with multi-tab event fan-out and last-tab shutdown, protocol + release version handshake check, requests wrapped with `ava-review.auth` recovery (preserving compose drafts when auth is canceled), redraws of panels, streams, diffs, and PR conversation views, `:AvaReview toggle`, `:AvaReview stream`, `:AvaReview comment`, `:AvaReview comment-mode`, `:AvaReview pr-comment`, `:AvaReview suggest`, `:AvaReview expand`, `:AvaReview conversation`, `:AvaReview submit`, `:AvaReview push`, `:AvaReview agent`, `:AvaReview send`, `:AvaReview prepass`, `streamProgress` and `threadsChanged`/`filesChanged`/`agentRound`/`worktreeStatusChanged`/`headMoved` handling (including the `Resolve myself` vs `Ask agent to resolve` restore-conflict prompt), and refcounted teardown |
| `ava-review.session.crash` (`lua/ava-review/session/crash.lua`) | Mid-review crash recovery: single automatic engine restart, `0600` timestamped crash log at `stdpath("state")/ava-review/engine-pr-<n>.log` (inside a `0700` state directory), `[read-only]` fallback on a second crash or failed restart handshake, and control-character sanitization for error messages |
| `ava-review.agent` (`lua/ava-review/agent/`: `init.lua`, `command.lua`, `dispatch.lua`, `window.lua`, `terminal.lua`, `delivery.lua`, `standalone.lua`, `reference.lua`) | Interactive coding-agent terminal coordinator built on Neovim's `:terminal` (`bufhidden = "hide"` so `:q`/`<C-q>`/`<M-q>`/`<leader>A` hide without quitting, proportional ~40% right vertical split or `horizontal`/`float`/`tab`, tab-breakout toggling, and on-demand `toggleterm.nvim` loading for `TermOpen` maps and `hl_term` shading without touching `toggleterm`'s window registry). `standalone.lua` manages per-tab standalone agent hosts outside `session.by_tab` (launching in the tab's `getcwd()` without `prepareAgentLaunch` RPC or `AVA_REVIEW_*` env vars, attaching `views.layout`, and cleaning up on `TabClosed`/`VimLeavePre`). `reference.lua` formats Visual-mode and ranged Ex selections into clickable Markdown `file:line` links across real files, review base splits, and diff stream buffers. `command.lua` handles argv parsing, configured Claude `--model` / `--effort` defaults, Codex `-c` composer keymap queueing defaults, and Claude Vim-mode detection; `window.lua` manages layout geometry and styling; `dispatch.lua` handles review dispatch confirmation (`ava-review.views.confirm`), `confirmSend`, `send`/`prep`/`prepass`/`resolve_conflicts`, and background float completion notices; `delivery.lua` handles cold-start Claude CLI `-- <prompt>` dispatch plus `\x1b[?2004h` readiness-gated serialized warm PTY bracketed paste with `VISUAL`-only `<Esc>` guard for both auto-submitted review dispatches (`enqueue_pty_dispatch`: `\24` + 50 ms + `\r` for Claude `chat:queueSubmit`, `\t` for Codex, or `\r` when `agent_queue_messages = false`) and non-submitting visual code-reference insertion (`enqueue_pty_insert`) |
| `ava-review.view_mode` | The global view mode (unified or split): the one remembered in `stdpath("state")/ava-review/view-mode`, else `setup({ view = ... })`'s |
| `ava-review.render.panel` | Pure: `SessionView` (and `collapsed_dirs`, sidebar `width`, `checkout_branch`, `hide_viewed`, `comment_mode`, and `comment_mode_key`) to lines, highlights, `rows`, `selectable_lines`, `paths`, `comment_mode_line`, `filter_line`, `summary_line`, and `conversation_line`. Wraps the title to the sidebar width. Under the title, shows `headRef -> baseRef` and, when the checked-out branch is a different name, `checkout <branch>`. Draws `[read-only]` and `dirty · ↑N ↓M` worktree status prefixes, the visual reviewed-files progress bar (`create_progress_bar_from_counts`: `█`/`░` + `X/Y (Z%)`) above `Conversation`, a dedicated clickable comment-mode pill line (`comments: [github] (gm)` with `[github]` in `AvaReviewThreadPublished`, `comments: [local] (gm)` with `[local]` in `AvaReviewThreadLocal`, or `comments: [local]` in unlinked local reviews), a dedicated clickable filter pill line (`filter: [u] all files` muted when off, `filter: [u] unviewed only` with `AvaReviewHunk` when on), the engine's `tree` as menu-style collapsible directories (`▾`/`▸`, omitting children under collapsed dirs; a directory shows a green `✓` when every changed file under it, including files in nested directories, is `VIEWED`, and a collapsed directory that is not fully viewed shows `(viewed/total)`) and indented files with `✎` on locally modified files, `[local]` (`AvaReviewLocalOnly`) on local-only worktree files, and `[G]`, `[NL]`, or `[G · NL]` thread badges (e.g. `[2 · 1L]`), the Conversation row with count, and `drafts N`, `local unsent N`, and `N waiting for GitHub` on the counts line. With `hide_viewed`, drops `VIEWED` files and directories whose changed files are all `VIEWED`, keeps `UNVIEWED` and `DISMISSED` files plus their ancestor directories, and shows `all files viewed` when every changed file is `VIEWED` |
| `ava-review.render.statusline` (`lua/ava-review/render/statusline.lua`) | Pure O(1) in-memory formatter backing `require("ava-review").statusline()`: formats `PR #N` / `LOCAL <branch>`, `[read-only]`, active comment mode (`[github]` / `[local]` via `ava-review.comments.mode`), `dirty ↑A ↓B` (with `dirty`, `↑A`, and `↓B` each included only when active/non-zero), `V/F viewed`, `D drafts`, `L local`, and `sync!` without spawning processes, making RPC calls, or loading `ava-review.session` |
| `ava-review.render.overlay` | Pure: `FileDiffView` to extmark specs (added lines and their changed words highlighted, removed lines as virtual lines with tabs expanded and optional syntax/contrast chunk splitting into `{ bg_group, fg_group }` arrays), and a base text to buffer lines |
| `ava-review.render.stream` | Pure: `StreamView` to one column (unified) or two aligned columns (split), with each line's target, `code_rows` metadata (including `change`) for per-file Treesitter highlighting and diff foreground contrast, file/hunk/thread navigation lines, inline thread EOL badges or expanded thread lines, commentable row anchors, fold ranges (`{ first, last, closed }`) for every file with body rows (viewed files closed, unviewed/dismissed open), `is_file_header_line` lookup, and the key that says when the stream must be fetched again |
| `ava-review.render.comment_text` (`lua/ava-review/render/comment_text/`: `init.lua` re-exports `body.lua`, `block_state.lua`, and `link_definitions.lua`) | Pure: GitHub comment bodies to readable text (`body.lua`). Anchor tags become Markdown links, images become italic bracket labels (`*[alt]*` or `*[image: filename]*`), and the HTML shapes seen on review comments (`picture`, `source`, `relative-time`, `hr`, comments, entities) are flattened. Fenced and inline code is left untouched. Before that, `strip_unused_link_definitions` (`link_definitions.lua`) drops the single-line link reference definitions no `[text][label]`, `[label][]`, or `[label]` link in the same body uses (bots such as Vercel's `[vc]: #...` and Supabase's `[supa]:...` append them and GitHub never shows them); referenced ones stay so render-markdown resolves the link, and every uncertain case keeps the text (lines in fenced code, raw HTML, `$$` math, or HTML comments, right after paragraph text, and the rest listed in [`decisions.md`](decisions.md#conversation-comments-are-extmark-cards-with-a-statuscolumn-rail)). `close_unterminated_blocks` (`block_state.lua`, which also holds the fence and raw block state link definition stripping shares) closes a body's last unclosed code fence (keeping the opener's indent) or raw `<pre>`, `<textarea>`, `<script>`, or `<style>` block so one comment (or the PR description) cannot swallow the Markdown after it |
| `ava-review.render.threads` | Pure: `ThreadPreview` lists to sign + EOL extmarks (`!` failed, `✎` draft, `◆` local via `AvaReviewThreadLocal`, `💬` open published, `✓` resolved), local status/promotion badges (`[local · unsent]`, `[local · sent #N]`, `[local · answered]`, `[promoted]`), expanded virtual lines (`:AvaReview expand`), reaction pills, floating popup message layouts, bracket-free local tags (`create_local_tags_from_thread`), and conversation comment cards (`card_layout.lua`, `card_header.lua`, `card_gutter.lua`): Markdown-safe header lines (`@login · time (edited) · tags`, a `name[bot]` login shown as `name (bot)`, `↳ ` on replies; `card_header.SYNC_TAGS` and `card_header.is_edited_message` are the one source for sync labels and the edit mark that popup and expanded-line `[label]` badges also use), bodies left as Markdown as written (root and reply alike), notes and reactions as inline virtual text on blank card lines, per-line card parts, extmark specs for the card background (the background-only `AvaReviewCommentCardLine` or `AvaReviewCommentReplyCardLine`) and rules, and the pure `statuscolumn` rail text (a reply card's rail, corners, and bottom edge two cells right inside the same five cells, so reply text starts at the root text column). Comment bodies go through `ava-review.render.comment_text` |
| `ava-review.render.submit` | Pure: `SubmitPreview`, selected `ReviewEvent`, and summary body to lines, highlights, `draft_anchors`, `event_lines`, `summary_lines`, and `footer_line` for `:AvaReview submit` |
| `ava-review.mouse` (`lua/ava-review/mouse.lua`) | Pure click-in-window guards and footer action token span parsing/hit-testing plus thin Neovim click passthrough (`passthrough`) and clamped cursor placement (`set_cursor_from_click`), shared across the sidebar panel, Command Palette, wizard steppers, diff stream, Submit Review modal, thread popup, PR conversation view, confirmation/auth modals, and cheatsheet |
| `ava-review.views.panel` | The panel window, with its options local to it so windows split from it do not inherit them. Operates as a vertical-only collapsible menu (`j`/`k` move between selectable rows, `h`/`<Left>` collapse directory or jump to parent, `l`/`<Right>` expand directory or open item, `<CR>`/`o`/`<LeftMouse>` open the PR conversation view or a file through `ava-review.views.main_window` with `<CR>`/`<LeftMouse>` toggling directories, `<C-t>`/`<C-v>`/`<C-x>` open the selected file, Diff summary, or PR conversation in a new duplicated review tab, vertical split, or horizontal split via configurable `config.keys.panel_open_*` and `<Plug>(ava-review-panel-open-*)`, outside `<LeftMouse>` passing through natively, `r` inline rename/move, `a` inline create, `v` toggles viewed for the file or directory under the cursor without reopening a closed editor (an already-open editor advances only when it is showing a file just marked viewed), `gc` comments the file or the Diff summary / Conversation row under the cursor, `gf` adds a file-level comment on a file row, `u` (or clicking the header filter pill) toggles a tab-specific filter of files and directories that still need review (inherited on `:tabnew`/`<C-t>`, kept across `gP`, not written to disk), clicking the header `comments:` pill toggles the session's active comment mode across sibling review tabs via `session.toggle_comment_mode`, and `?` opens the keyboard shortcuts cheatsheet), and supports toggling/reopening via `:AvaReview panel` / `gP`. Collapse is read from `view.collapsedDirs` on every render (matching joined lone-child segments against collapsed intermediate prefixes), and a directory key sends `setCollapsed` only when the collapsed bit changes, syncing panels across sibling review tabs without opening or refreshing diff streams. Each redraw passes the window width and the worktree's checked-out branch (`git branch --show-current`) into `ava-review.render.panel`. While the sidebar is focused, the cursor block is hidden and the current row uses a cursorline 5% brighter in OKLab, with each text fragment boosted by 30% contrast (with a 4.5:1 WCAG AA floor and 65% chroma retention for chromatic highlights) against that background across dark and light colorschemes; leaving the row or the sidebar restores the original colors. File and directory rows stay one line: a focused row wider than the sidebar extends past it, or a borderless tooltip shows the full path when the line cannot fit on screen |
| `ava-review.views.panel_cursor` (`lua/ava-review/views/panel_cursor/`: `init.lua`, `fragments.lua`, `overflow.lua`) | Sidebar selection visuals. Pure helpers split a row into highlight fragments, compute the toned-down 5% OKLab selection background (`BACKGROUND_BRIGHTEN = 0.05`) and shared foreground contrast boost (`boost_selection_foreground`: 30% contrast boost, 4.5:1 WCAG AA floor, 65% chroma retention), plan whether a clipped file or directory name extends past the sidebar or falls back to a path tooltip, and pad that tooltip. The window shell hides the cursor, paints the selection row, and opens or closes the overflow extension or `AvaReviewPanelTooltip` float using the same background and boosted contrast |
| `ava-review.views.layout` (`lua/ava-review/views/layout.lua`) | Pure layout width calculator (`create_layout_widths_from_state`), tab-scoped window topology reconciler (`WinEnter`, `WinNew`, `WinClosed`, `BufWinEnter`, `VimResized`), and explicit `reset(session)` handler (backing `<C-w>=` and `:AvaReview reset-layout`): tracks `last_editor_win`, keeps sidebar and vertical AI agent splits at configured side widths (or one-shot `pending_clone_widths` during tab cloning, cleared by `reset`) when an editor is open, expands the AI split to fill main width when the editor closes, restores horizontal agent split height via `ava-review.agent.window.get_horizontal_height`, equalizes middle editor splits via `:wincmd =`, re-renders the sidebar header when its width changes, clamps gracefully on narrow terminals, and preserves manual resizes while topology is unchanged |
| `ava-review.views.panel_paths` (`lua/ava-review/views/panel_paths.lua`) | Pure path resolution and validation for inline sidebar rename and create inputs: plain names resolve as siblings/children, paths containing `/` resolve from project root, `./` and `../` resolve from the current directory, trailing `/` in create marks a directory, and worktree-escape or `.git` targets are rejected |
| `ava-review.views.panel_input` (`lua/ava-review/views/panel_input.lua`) | Anchored inline floating input box for sidebar `r` (rename/move) and `a` (create) with live virtual-line path-resolution hints, inline validation errors, `ava-review.lsp_files` dispatch, and immediate `refreshWorktree` RPC refresh |
| `ava-review.lsp_files` (`lua/ava-review/lsp_files/`: `init.lua`, `clients.lua`, `buffers.lua`) | Self-contained native Neovim LSP `workspace/willRenameFiles`/`didRenameFiles` and `workspace/willCreateFiles`/`didCreateFiles` orchestration with cold-start client attach, atomic failure/timeout confirmation prompt, APFS case-only two-step rename safety, dirty-buffer snapshots, `WorkspaceEdit` application, clean-buffer autosave, and open-buffer path updates |
| `ava-review.views.main_window` | The editor area beside the panel where files, splits, stream, and conversation open; side windows (`vim.w.ava_review_side`) never count. Tracks `last_editor_win` per tab, validates plain paths inside the worktree (`validate_worktree_path`) before opening or splitting (`..`, `.`, absolute paths, and escaping/dangling/looping symlinks are refused), and opens vertical (`"right"`) and horizontal (`"below"`) splits via `open_split` without breaking split-diff `[base \| file]` pairs |
| `ava-review.views.diff` (`lua/ava-review/views/diff/`: `init.lua`, `contrast.lua`, `paths.lua`, `threads.lua`) | Every window in a review tab that shows a changed file gets its `fileDiff`: extmark overlays with contrast-adjusted syntax chunks on removed virtual lines plus thread signs/previews (unified) or a read-only `ava-review://base/...` window with `diffthis`, window-local `winhighlight` mapping `DiffAdd`/`DiffChange`/`DiffDelete`/`DiffText` to the softer `AvaReviewDiff*` background-only tints, and side-split thread markers (split). `contrast.lua` attaches a single viewport-scoped `nvim_set_decoration_provider` gated strictly to active `ava-review` diff windows (lifting `Normal` at priority 45, Treesitter at 115, and LSP semantic tokens at 135 on visible diff lines up to 1,000 bytes, using `nvim_win_call` + `diff_hlID` for split windows). Manages window `signcolumn` when threads exist, redraws threads on `threadsChanged`, shares one `BufWritePost` anchor-update hook per `ReviewCore`, and checks all sibling tabs before clearing buffer-level diff/thread extmarks when a window leaves a buffer. A toggle or moved head redraws all, a save refreshes that buffer across sibling tabs. A failed `fileDiff` is asked for again only after a toggle or moved commits |
| `ava-review.views.stream` | `ava-review://stream/<n>` in the main window: opened once the pull request first syncs (replacing the loading buffer, never over a file the reviewer opened), fetched again when its key (the view and the mode) changes, after a save, on `threadsChanged` / `filesChanged`, and on a toggle; a toggle while a request is in flight fetches it again in the new mode. Applies per-file Treesitter highlighting via `ava-review.views.stream.syntax` underneath background-only line/word diff extmarks. Split adds a scroll- and cursor-bound `ava-review://stream/<n>/base` window on the left, wiped with its window; once the reviewer opens their own buffer there, that window is theirs (no longer a side window, never reused as the left half) and the next draw opens a new left half. Only the answer to the latest `stream` request is drawn, recorded as the view it was asked for. `ava-review.views.stream.folds` creates manual fold ranges for every file with body rows (starting viewed files closed and unviewed/dismissed files open while preserving window view across redraws), renders collapsed headers with a `▸` indicator via `foldtext()`, and synchronizes folds across split panes with `syncbind`. `<CR>` opens a file only through `ava-review.views.main_window` (on a closed fold, at the file's top; a refused path leaves the stream as it was), `h`/`<Left>` on a file header collapses an expanded file diff (staying closed on a collapsed fold and retaining normal horizontal movement inside file contents), `l`/`<Right>` expands a collapsed file diff across split panes (retaining normal horizontal movement on expanded lines), `zo`/`zc`/`za` open/close/toggle folds across split panes, `v` toggles viewed and moves on only when the redraw it caused arrives, `]f` `[f` `]h` `[h` `]t` `[t` move between files, hunks, and threads (skipping hunks and threads in closed folds), `?` opens the keyboard shortcuts cheatsheet, and buffer comment keys (`gc`, `gC`, `gf`, `gt`) resolve anchors/threads per active side. An answer that arrives after the review closed is dropped |
| `ava-review.views.stream.syntax` (`lua/ava-review/views/stream/syntax.lua`) | Per-file Treesitter highlighting over rendered diff stream buffers (`ava-review-stream-syntax` namespace beneath background-only diff tints): parses the full worktree file when available and indexes spans by `right_line` so mid-file hunks (such as indented YAML or multiline blocks) retain full-file language context, falls back to hunk-separated dedented parsing (`dedent_lines`) with per-line error recovery for removed rows and missing files, applies contrast-adjusted `Normal` fallbacks (priority 85) and contrast-adjusted Treesitter groups (priority 90) on added/removed rows while keeping context rows raw, exports `collect_line_spans` for reuse in unified overlay removed virtual lines, and skips files over 5,000 rows |
| `ava-review.views.confirm` (`lua/ava-review/views/confirm.lua`) | Reusable centered rounded floating confirmation modal (keyboard `j`/`k`/`gg`/`G`/`<CR>`/`q`/`<Esc>` plus `<LeftMouse>` clicks and single-fire `WinClosed` cancel guard) backing both `gS` / `:AvaReview send` and final GitHub review submission confirmation |
| `ava-review.views.cheatsheet` (`lua/ava-review/views/cheatsheet.lua`) | Centered scrollable rounded floating keyboard shortcuts modal (`:AvaReview keys` and `?` in read-only Ava Review UI buffers), covering PR Sidebar Panel navigation and file ops, diff/stream keys, comments/threads/submit, and Review Session & Agent (`gp`, `gm`, `gP`, `<C-w>=`, `gS`, `gs`, `<leader>A`, and hide-without-quitting keys) reflecting live `ava-review.config.keys` overrides and disabled keys (`q`/`<Esc>`/`?` close) |
| `ava-review.views.loading` (`lua/ava-review/views/loading.lua`) | Live 4-stage PR open loading view (`ava-review://loading/<n>`) with a 100 ms `uv` spinner showing checkout stderr, engine startup, GitHub sync, and `streamProgress` per-file percentage progress bar until the first stream draws |
| `ava-review.views.threads` | Places thread signs, EOL previews, and expanded blocks on diff buffers (`LEFT` threads on the base buffer in split mode, `RIGHT` and `file` threads on the file buffer), maintains live `ava-review-local-anchors` extmarks for `RIGHT` local `line`/`range` threads, and handles `gt`, `]t` / `[t`, and `:AvaReview expand` |
| `ava-review.views.conversation` | `ava-review://conversation/<n>` in the main window beside the panel: lists top-level PR comments (`anchor.kind == "pr"`) as cards, with replies as nested cards under the root comment. Buffer text stays Markdown for the reviewer's Markdown renderer; card backgrounds and rules are extmarks, and `ava-review.views.conversation.gutter` draws each card's rail through a `statuscolumn` evaluated per screen row (its box-drawing rail assumes `ambiwidth=single`). A reply card nests by its rail, not its text: the gutter draws the reply's rail, corners, and bottom edge two cells right, and reply text starts at the root text column, so soft-wrapped rows and render-markdown's virtual lines (wide tables, long quotes, rows with long links) stay aligned (see [`decisions.md`](decisions.md#reply-cards-nest-by-their-rail-and-card-lines-are-painted-background-only)). Card text does not depend on the window width; the rules run `columns` cells, so the view caches the threads it drew and redraws them on `VimResized` and when the buffer is shown again outside `show()` (`BufWinEnter`, for `:b`, `<C-^>`, or `<C-o>`) only when `columns` grew past the painted rule width (a shrink redraws nothing, since the window clips the rules). Every repaint keeps the cursor on its message (or, outside every message, at its offset after the nearest preceding message, or on the footer), so a refresh that changes the cards above it never moves it into another card. The card window options (`wrap`, `linebreak`, `breakindent`, `showbreak=NONE`, no numbers, signs, folds, `scrollbind`, or `cursorbind`, the `statuscolumn`) are set with `scope = "local"`, which Neovim keeps per buffer in a window, so files and diffs shown later in the main window keep their own. Keys are `c` and `gc` (new standalone PR comment), `r` (reply to local PR thread), `e` (edit), `d` (delete), `p` (promote local thread to GitHub), `s` (send local thread to agent), `+` (react), `X` (retry), `?` (keyboard shortcuts), and `q` (close), refreshing on `threadsChanged` |
| `ava-review.views.submit` | Centered floating `:AvaReview submit` modal (`1`/`2`/`3` review event, `e` summary sub-editor, `<CR>` jump to draft or trigger submit, `<C-s>` trigger submit, `q`/`<Esc>` cancel) gated by `ava-review.views.confirm` stating exact review action, draft count, and summary status before sending `submitReview` |
| `ava-review.comments.popup` | Floating thread inspector at the cursor: opens scrolled to the start of the last comment (`scroll_to_last_message`, snapping `topline` when a tall or wrapped final comment exceeds popup height), auto-closes when `R` marks a thread resolved (keeping open and refreshing when unresolving), and dispatches `r` reply, `e` edit, `d` delete, `p` promote local thread to GitHub, `s` send local thread to agent, `+` reaction picker, `X` retry, and `q`/`<Esc>` close |
| `ava-review.comments.reply_history` | Stacked two-pane floating geometry (`create_stacked_geometry`) and read-only, pre-scrolled thread history float docked directly above `ava-review.comments.compose` during replies (`<Tab>`/`<C-w>j` focus reply, `q`/`<Esc>` cancel, `<C-s>` submit) |
| `ava-review.comments.mode` (`lua/ava-review/comments/mode.lua`) | Pure, dependency-free comment-mode helpers (`is_valid_mode`, `build_badge_from_mode`, `toggle_mode_value`, `is_unlinked_local_session`, `get_active_mode_from_session`) shared by `ava-review.render.statusline`, `ava-review.render.panel`, `ava-review.views.panel`, `ava-review.comments.compose`, `ava-review.tui.context`, and `ava-review.session.comments` |
| `ava-review.comments.target` (`lua/ava-review/comments/target.lua`) | Pure choice of the comment `gc`, `gf`, `gC`, or `gp` opens. `gc` stays a line comment on a diff line, and opens a file comment or a standalone PR comment only when that is the only comment the location can take |
| `ava-review.comments.compose` (`lua/ava-review/comments/compose/`: `init.lua`, `editor.lua`) | Floating markdown compose buffer titled with concise `[github]` or `[local]` mode badges (via pure badge and title builders in `editor.lua`) for new comments, replies (docking `ava-review.comments.reply_history` above the reply box when the thread has messages, with `<Tab>`/`<C-w>k` pane switching and shared cancel/submit/wipeout teardown), edits, local-thread promotion (`open_promote`), `<C-g>` target switching (`github` vs `local`, persisting `session.compose_destination` and immediately refreshing sidebar and statusline indicators via `session.refresh_comment_mode_ui`), `editor.sync_destination` for keeping an open toggleable float in sync with `:AvaReview comment-mode`, `<M-s>` alternate-target submit, local-only destination lock (locks target to `local` and disables GitHub switching on local-only worktree files), and `<C-g>s` suggestion fences (`<C-s>` submits, `q`/`<Esc>` cancels) |
| `ava-review.comments.mentions` | `@mention` completion via `<C-x><C-o>` (`omnifunc`) and an optional `nvim-cmp` source (`ava_review_mentions`) backed by `mentions` |
| `ava-review.comments.suggest` | `:AvaReview suggest`: turns the local edit around the cursor into a GitHub draft `suggestion` comment via `suggestFromEdit` and reverts only that hunk in the buffer (and on disk when already saved) |

The panel, the agent split, a split view's base window, and the stream's left
half are side windows (the panel by its window id, the others by the window
variable `ava_review_side`), so files and the stream always open in the main window.

Removed lines are virtual text, so Neovim draws any control character in them
as `^[`, `^M` or `^@` rather than sending it to the terminal. Lines removed
above line 1 are virtual lines above it, which Neovim keeps hidden until the
user scrolls up, so `ava-review.views.diff` scrolls a window at the top of the file to
show them.

Text from the pull request (file names, the title, `gh`'s errors) is
untrusted. It reaches Ex commands only through `vim.fn.fnameescape`, and a file
is opened by its path inside the worktree, so a name like `+cmd` or `%` is
taken literally. The renderer folds newlines into spaces, because a buffer
line cannot hold one. `ava-review.rpc` dispatches each line of engine output on its
own, so a callback that raises cannot swallow the messages after it.

## Tests

- `cargo test --workspace --all-features`: the engine against fakes, the
  adapters, the protocol and Unix socket server over in-memory streams and
  sockets (including ordered `streamProgress` notifications before `stream`
  responses), `cli-tui` pure schema/state/render unit tests, CLI schema
  completeness and answer conversions (`crates/ava-review/src/tui_schema/tests/`),
  CLI socket/fallback flows (`crates/ava-review/tests/agent_cli.rs`), and the
  dependency rule (`crates/ava-review/tests/dependency_rule.rs`).
- `./scripts/test-lua.sh`: headless Neovim specs against
  `tests/lua/fixtures/fake_engine.sh` (and `crashing_engine.sh`, an engine
  that dies at startup). The fake engine speaks protocol 9, emits
  `streamProgress` during `stream`, answers plugin-issued v9 requests (`push`,
  `fileDiff`, `stream`, `setViewed`, `threads`, `mentions`, `comment`, `reply`,
  `editMessage`, `deleteMessage`, `setResolved`, `toggleReaction`,
  `retryMessage`, `anchoredLines`, `suggestFromEdit`, `submitPreview`,
  `submitReview`, `promoteThread`, `prepareAgentLaunch`, `prepareSend`,
  `confirmSend`, `preparePrepass`, `prepareConflictResolution`,
  `updateLocalAnchors`, `refreshWorktree`; `agentReply` and `prepassWrite` are
  driven by `ava-review` over the Unix socket and covered in `review-rpc` /
  `ava-review` Rust tests), and logs the requests it gets
  (`tests/lua/tui_schema_spec.lua`, `tests/lua/tui_render_spec.lua`,
  `tests/lua/tui_wizard_spec.lua`, `tests/lua/palette_and_open_picker_spec.lua`,
  `tests/lua/highlights_spec.lua`, `tests/lua/highlights_contrast_spec.lua`,
  `tests/lua/stream_syntax_spec.lua`, `tests/lua/diff_contrast_spec.lua`,
  `tests/lua/cheatsheet_spec.lua`, `tests/lua/loading_view_spec.lua`,
  `tests/lua/agent_spec.lua`, `tests/lua/agent_command_spec.lua`,
  `tests/lua/agent_terminal_spec.lua`, `tests/lua/agent_delivery_spec.lua`,
  `tests/lua/agent_reference_spec.lua`, `tests/lua/agent_standalone_spec.lua`,
  `tests/lua/confirm_view_spec.lua`, `tests/lua/session_shortcuts_spec.lua`,
  `tests/lua/shortcut_conventions_spec.lua`,
  `tests/lua/build_and_binary_spec.lua`,
  `tests/lua/push_and_head_moved_spec.lua`,
  `tests/lua/session_lifecycle_spec.lua`, `tests/lua/statusline_spec.lua`,
  `tests/lua/panel_render_spec.lua`, `tests/lua/panel_view_spec.lua`,
  `tests/lua/panel_paths_spec.lua`, `tests/lua/panel_input_spec.lua`,
  `tests/lua/lsp_files_spec.lua`, `tests/lua/compose_spec.lua`,
  `tests/lua/comment_mode_spec.lua`, `tests/lua/auth_spec.lua`, `tests/lua/auth_integration_spec.lua`,
  `tests/lua/repo_picker_spec.lua`, `tests/lua/comment_cards_spec.lua`,
  `tests/lua/conversation_gutter_spec.lua`, and `tests/lua/rpc_spec.lua` cover the
  declarative TUI engine, Command Palette, non-repo owner/repository picker,
  global `gh` authentication recovery, `:AvaReview open` PR picker, blended diff
  highlights, stream Treesitter syntax,
  `:AvaReview keys` cheatsheet, live 4-stage loading view, agent dispatch, bundled
  binary discovery/`build.lua`/`:checkhealth ava-review`, push, head-move conflict
  prompts, crash auto-restart/read-only fallback, `statusline()`, collapsible
  sidebar menu, inline path resolution/input, native LSP rename/create,
  local-only compose destination locking, conversation comment cards, and
  four-tier shortcut conventions and `<Plug>(ava-review-*)` parity).
  The script points `XDG_STATE_HOME` at a temporary directory, so specs never
  touch the real remembered view mode or crash logs.
- `just check` runs both plus formatting and clippy.
