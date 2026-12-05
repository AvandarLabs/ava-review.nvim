# Multi-Tab Review Sessions and Sidebar Open-Target Shortcuts Design

## Intent and Why

Today `ava-review.nvim` assumes a strict 1:1 mapping between a Neovim tabpage and a pull request or local worktree review session. Running `:tabnew` inside a review tab drops the reviewer into a blank non-Ava Review tab without the diff sidebar, diff overlays, or review keymaps. Reviewers often want to compare multiple files across tabs, inspect a reference file while keeping another tab focused on unviewed changes, or run a second independent coding-agent conversation in another tab without losing shared review progress.

In addition, opening files from the diff sidebar panel (`ava-review.views.panel`) currently only replaces the single main editor buffer (`<CR>`, `o`, `<LeftMouse>`). Reviewers also need fast sidebar shortcuts to open a file directly in a new review tab or in a vertical or horizontal split inside the current tab's editor area.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Running `:tabnew` (or `:tabedit`) while inside any panel of a ready Ava Review tab (diff sidebar, editor file, diff stream, conversation/summary, or coding-agent terminal) duplicates the review tab in the exact same visual state: diff sidebar (if open, with its width, cursor, and `u` filter), editor window layout (file(s), stream, conversation/summary, splits, cursors, scroll positions), and coding-agent panel (if open, with its layout direction/size).
  - Duplicate open coding-agent panels as a **new** agent session (never sharing or resuming another tab's live agent session), while still connecting every tab's agent to the same review engine's `AVA_REVIEW_SOCKET`.
  - Keep tabs independent after creation: each tab can view different files, hold different splits, toggle its own `u` unviewed filter, resize its own panels manually, and open/hide/close its own agent terminal.
  - Keep review state synced in real time across all tabs of the same review: file viewed/dismissed/unviewed statuses, collapsed/expanded sidebar directories, local and GitHub comments/threads/reactions/resolutions/drafts, worktree status, file changes, and head moves.
  - Run a single `ava-review serve` engine process per PR or local worktree review, shutting it down only when the last tab for that review closes (`:tabclose` or `:AvaReview close`).
  - Add sidebar shortcuts `<C-t>` (open in a new review tab, mirroring `:tabnew` including a fresh agent session if open), `<C-v>` (open in a vertical split in the current editor), and `<C-x>` (open in a horizontal split in the current editor), configurable via `config.keys` and documented in `:AvaReview keys` and `docs/`.
- **Non-Goals:**
  - Persisting multiple agent session IDs across Neovim restarts in `session.json` (only the primary review agent session remains persisted; secondary tabs always start fresh sessions).
  - Supporting different diff view modes (`unified` vs `split`) or different inline thread expansion states (`:AvaReview expand`) across tabs of the same review.
  - Adding new `:AvaReview` subcommands or CLI flags (this feature hooks native Neovim `:tabnew` and adds sidebar panel shortcuts).
  - Syncing manual panel resizes, cursor positions, open files, or sidebar `u` filter toggles across tabs after a tab is cloned.
- **Anti-Goals:**
  - Spawning multiple `ava-review serve` daemons for the same PR or worktree (which would fight over `session.json`'s single socket/PID, double-poll GitHub, and contend on `local.lock`).
  - Sharing a single Claude/Codex session UUID or terminal buffer across two tabs, or overwriting the persisted primary `agentSessionId` when a secondary tab launches an agent first.
  - Intercepting internal `ava-review` `:tabnew` calls (`:AvaReview open`, `:AvaReview local`, `agent_direction = "tab"`) or hijacking `<C-w>T` agent window breakouts.
  - Clearing shared file buffer diff/thread extmarks when one tab switches away from a file that another tab still displays.

## Constraints

- **Engine/frontend dependency boundary:** Generic Rust crates (`crates/review-*`) never depend on Neovim, Lua, or TUI libraries. Agent session UUID allocation rules remain in `review-core`.
- **Protocol lockstep:** Changing `prepareAgentLaunch` params bumps `PROTOCOL_VERSION` from `13` to `14` in `crates/review-rpc/src/protocol.rs`, `lua/ava-review/rpc.lua`, `tests/lua/fixtures/fake_engine.sh`, and `docs/protocol.md`.
- **View module API stability:** Existing Lua view modules (`panel`, `stream`, `conversation`, `diff`, `layout`, `agent`, `popup`, `compose`, `submit`, `main_window`) continue operating on a per-tab `session` object so all existing unit specs and contracts remain clean.
- **Path safety:** Opening files in a new tab or split from the sidebar validates paths inside `session.worktree` before creating any split window or new tab, preventing dangling empty splits or tabs on refused paths.
- **No em dashes** in code comments, strings, or documentation.

## Approaches Considered

1. **Shared `ReviewCore` + per-tab `TabSession` facades + engine-owned `fresh` agent launch (Chosen):**
   - Extract engine ownership and review-wide state (`client`, `view`, `worktree`, `mode`, `number`, `repo`, `ready`, `is_read_only`, `threads_expanded`, `buf_threads`, `local_anchor_marks`, `BufWritePost` hook) into a shared `ReviewCore` referenced by every tab's `TabSession` in `session.by_tab[tab]`.
   - Add an optional `fresh?: boolean` param to `prepareAgentLaunch` (protocol `13 -> 14`). When `fresh: true`, `review-core` allocates a fresh RFC 4122 v4 UUID (`isResume = false`) via `next_local_id` without overwriting `session.json`'s `agentSessionId` or `agentKind`, returning the live `socket` and `profile`.
   - Trade-off: requires a small protocol bump (`13 -> 14`) and binary rebuild, in exchange for clean Rust ownership of session-ID generation, zero pollution of the persisted primary agent session, and minimal churn across ~30 Lua modules/specs.
2. **Same Lua `ReviewCore` + `TabSession` architecture, with Lua-only fresh agent launches (Not chosen):**
   - Keep protocol v13 unchanged; secondary tabs call existing `prepareAgentLaunch` and strip `sessionId` / force `isResume = false` in Lua.
   - Trade-off: avoids a Rust change, but if a secondary tab opens an agent before the primary tab does, `prepareAgentLaunch` still writes an unused `agentSessionId` to `session.json`, and fresh-session allocation cannot be reused by future non-Neovim frontends.
3. **Dropped alternatives:**
   - *One `ava-review serve` process per tab:* breaks the single-socket/single-PID `session.json` model, doubles GitHub polling, and introduces sync lag and lock contention.
   - *Single shared `session` object with `(session, tab)` threaded through every view module:* requires invasive signature churn across all view modules and tests for no functional advantage over per-tab facades.

## Decisions Settled by the User

- **A1 (Sidebar `u` filter):** Tab-specific. Inherited from the source tab on `:tabnew` / `<C-t>`, then toggled independently per tab.
- **A2 (`:AvaReview close` with multiple tabs):** Closes only the current tab; the shared engine shuts down only when the last tab for that review closes.
- **A3 (Sidebar `<C-t>` when agent panel is open):** Mirrors `:tabnew` and opens a fresh agent session in the new tab if the source tab currently has an open agent panel.
- **A4 (Sidebar open-target shortcuts):** `<C-t>` (open in new tab), `<C-v>` (open in vertical split), `<C-x>` (open in horizontal split).
- **B1 (Fresh agent launch mechanism):** Approach 1 (engine-owned `fresh?: boolean` param on `prepareAgentLaunch`, protocol `13 -> 14`).

## Detailed Design

### 1. Rust Engine and JSON-RPC Protocol (`PROTOCOL_VERSION = 14`)

- **`crates/review-core/src/session/agent_loop.rs`:**
  - Keep `prepare_agent_launch(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan>` for primary launches (preserving existing callers and behavior).
  - Add `prepare_agent_launch_fresh(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan>` (or a private helper shared by both):
    - Clones `self.saved`, increments `updated_saved.local.next_local_id += 1`, derives a new RFC 4122 v4 UUID via `build_uuid_v4_from_seed(seed, self.ports.clock.now(), updated_saved.local.next_local_id)`.
    - Does **not** modify `updated_saved.session.agent_session_id` or `updated_saved.session.agent_kind`.
    - Saves `updated_saved` (persisting the incremented `next_local_id` so UUID seeds remain strictly monotonic) and commits `self.saved = updated_saved` on success.
    - Returns `AgentLaunchPlan { kind, session_id, is_resume: false, socket: self.saved.session.socket.clone(), profile: AgentProfile::from_kind(kind) }`.
- **`crates/review-rpc/src/params.rs`:**
  - Add `get_optional_bool_from_params(params: &Value, name: &str) -> Result<Option<bool>, RpcError>` matching `get_optional_string_from_params` semantics (returns `Ok(None)` when omitted or `null`, `Ok(Some(b))` for boolean, `INVALID_PARAMS` otherwise).
- **`crates/review-rpc/src/server/agent.rs`:**
  - In `"prepareAgentLaunch"`: parse `kind = get_agent_kind_from_params(params)?` and `is_fresh = get_optional_bool_from_params(params, "fresh")?.unwrap_or(false)`. Dispatch to `prepare_agent_launch_fresh(kind)` when `is_fresh`, else `prepare_agent_launch(kind)`.
  - `prepareAgentLaunch` stays stdio-only (still refused over `AVA_REVIEW_SOCKET`).
- **Protocol version lockstep:**
  - Bump `PROTOCOL_VERSION` from `13` to `14` in `crates/review-rpc/src/protocol.rs`, `lua/ava-review/rpc.lua`, `tests/lua/fixtures/fake_engine.sh`, and `docs/protocol.md`.
  - Update `tests/lua/fixtures/fake_engine.sh` so `prepareAgentLaunch` checks for `"fresh":true` and emits a monotonically incremented distinct UUID with `"isResume":false` (while preserving existing resume behavior when `fresh` is absent or `false`).

### 2. Shared `ReviewCore` and Per-Tab `TabSession` (`lua/ava-review/session/`)

Create a dedicated `lua/ava-review/session/core.lua` helper that constructs `ReviewCore` and `TabSession` objects cleanly:

- **`ReviewCore` (one per active PR or local worktree review):**
  - Holds review-scoped identity and engine state:
    - `id`: monotonic integer identifier (for unique augroups and auth prompt keys like `"sync:core-" .. core.id`).
    - `mode` (`"pr"` | `"local"`), `number`, `repo`, `worktree`, `branch`, `base_ref`.
    - `client`, `view`, `ready`, `is_read_only`, `has_restarted`, `closing`.
    - `tabs`: ordered list or set keyed by tab handle `{ [tab] = tab_session }` of attached live tabs.
    - `primary_agent_tab`: tab handle that claimed the persisted primary agent session (initially `nil`).
    - `threads_expanded` (boolean, default `false`), `buf_threads` (`{}`), `local_anchor_marks` (`{}`).
    - `checkout_branch`, `checkout_branch_known`.
    - `buf_write_group`: single Neovim augroup id for `BufWritePost` on changed files in `worktree`.
    - `stream_progress_handle`: active stream progress toast handle.
    - `last_stream`: optional `{ key = string, data = StreamView }` cache of the last fetched stream payload so cloning a tab showing the stream can render immediately without waiting on a round trip.
- **`TabSession` (one per review tab in `session.by_tab[tab]`):**
  - Stores a direct reference `core` and tab-local fields:
    - `tab`, `buf_key_value`, `closing`, `is_cloned`, `placeholder_buf`, `loading`.
    - `panel`, `panel_hide_viewed`, `panel_collapsed_dirs`.
    - `stream`, `stream_opened`, `conversation`.
    - `diff` (`{ applied, splits, failed, saved_signcolumn, group }`).
    - `layout_group`, `layout_topology_key`, `layout_reconciling`, `layout_widths` (`{ panel?, agent? }`).
    - `last_editor_win`.
    - `agent`, `agent_pending_callbacks`, `agent_confirm`.
    - `popup`, `compose`, `compose_request_id`, `compose_destination`, `submit`, `submit_request_id`, `active_progress`.
  - Uses a lightweight metatable proxy (`__index` / `__newindex`) for the explicit allowlist `SHARED_CORE_KEYS`:
    - `client`, `view`, `worktree`, `mode`, `number`, `repo`, `branch`, `base_ref`, `ready`, `is_read_only`, `has_restarted`, `threads_expanded`, `buf_threads`, `local_anchor_marks`, `checkout_branch`, `checkout_branch_known`, `stream_progress_handle`, `last_stream`.
    - Reading or writing any key in `SHARED_CORE_KEYS` proxies directly to `rawget(self, "core")[key]`. Every other key reads/writes directly on the `TabSession` table via `rawset`.
  - Provide helper `core_mod.list_tabs(session)` returning all valid, non-closing sibling `TabSession`s belonging to `session.core` (or `{ session }` when `session.core == nil`, preserving backwards compatibility with unit tests that construct plain table session doubles).
  - Provide helper `core_mod.find_preferred_tab(session)` returning the currently active tab if it belongs to `session.core`, otherwise the first valid non-closing tab in `core.tabs` (used for conflict-resolution prompts and `:AvaReview open` reuse).

- **Buffer naming (`session.buf_key`):**
  - Existing `M.buf_key(session)` already produces unique per-tab keys on collision (`<pr>-tab<tab>` or `local-<tab>`), so each cloned tab automatically gets distinct `ava-review://panel/<key>`, `ava-review://stream/<key>`, `ava-review://stream/<key>/base`, `ava-review://conversation/<key>`, `ava-review://base/<key>/<path>`, and `ava-review://deleted/<key>/<path>` buffers.
  - When `base_key` (`tostring(session.number)`) is already taken by another live tab with the **same `core`** (or same `number` and `repo`), skip the cross-repo `repo_key` fallback and go straight to `base_key .. "-tab" .. tostring(session.tab)` (reserving `repo_key` strictly for cross-repo PR number collisions). If a tab with `base_key` closes later, existing cloned tabs keep their cached `buf_key_value`.

### 3. Review-State Sync, Event Fan-Out, and Shared Buffer Safety

- **Event fan-out (`lua/ava-review/session/init.lua`, `events.lua`, `commands.lua`, `comments.lua`):**
  - `engine.spawn` binds `on_notification` and `on_exit` to the shared `core` (not a single tab handle that could close while sibling tabs remain!).
  - When a notification arrives on `core`, resolve an active representative tab (`core_mod.find_preferred_tab`) and dispatch once:
    - **`show(session, view)`:** Updates `core.view` once, upgrades local->PR once (emitting the `"Linked to PR #N"` info toast once), then iterates every sibling tab in `core_mod.list_tabs(session)`:
      - Renders `tab_session`'s panel (`panel.render`).
      - If `not tab_session.stream_opened`: sets `tab_session.stream_opened = true` and calls `stream.show(tab_session, { only_if_free = true })` (cloned tabs set `stream_opened = true` at creation so they never overwrite their cloned editor).
      - Else: calls `stream.refresh(tab_session)` (no-op if stream is not visible in that tab).
      - If commits changed: `diff.redraw_all(tab_session)`, else `diff.reconcile(tab_session)`.
    - **`show_panel_only(session, view)` (used by `setCollapsed`):** Updates `core.view` once and calls `panel.render(tab_session, normalized_view)` for every sibling tab in `core_mod.list_tabs(session)`. Collapsing or expanding a directory in Tab 1 immediately updates Tab 2's sidebar without touching Tab 2's open file or stream.
    - **`viewedChanged`:** Calls `show` (fans out panel render, stream refresh, diff reconcile). `advance_after_viewed` stays strictly inside the `setViewed` request callback of the tab where `v`/`gv` was pressed, so sibling tabs never jump files.
    - **`threadsChanged`:** Updates `core.view` once, then for every sibling tab: `panel.render`, `diff.redraw_threads`, `stream.refresh(..., true)`, `conversation.refresh`, `popup.refresh_open`.
    - **`filesChanged`:** Runs `pcall(vim.cmd, "silent! checktime")` once, then for every sibling tab: `panel.render`, `diff.redraw_all`, `stream.refresh(..., true)`.
    - **`agentRound`:** Updates `core.view` once, then for every sibling tab: `panel.render`, `diff.redraw_threads`, `stream.refresh(..., true)`.
    - **`agentReplied`:** Updates `core.view` once, then for every sibling tab: `panel.render`, `conversation.refresh`, `popup.refresh_open(tab_session, params.threadId)`. Fires the info toast **once**.
    - **`agentPrepassWritten`:** Updates `core.view` once, renders panels across all sibling tabs, fires the info toast **once**.
    - **`worktreeStatusChanged`:** Updates `core.view` once, renders panels across all sibling tabs.
    - **`synced`:** Calls `show` (fans out), then if `delta` indicates file or comment changes, redraws diffs/threads/conversation/popup/stream across all sibling tabs; fires the sync-delta toast **once**.
    - **`headMoved`:** Runs `checktime` once, calls `show` (fans out), refreshes worktree views across all sibling tabs when `fastForwarded` or `restoreConflict`, and fires the toast or conflict prompt **once** (targeting `core_mod.find_preferred_tab` so "Resolve myself" / "Ask agent to resolve" acts in the active review tab).
    - **`syncFailed`:** Updates `core.view.sync`, renders panels and closes loading buffers across sibling tabs, and invokes `ava-review.auth.prompt_and_resume` once keyed by `"sync:core-" .. core.id`.
    - **`expand_current` (`:AvaReview expand`):** Toggles `core.threads_expanded` once, calls `threads.redraw_all(session)` (redraws every cached buffer once), and calls `stream.refresh(tab_session, true)` on every sibling tab.
    - **`toggle_view` / `set_view_mode`:** Continues iterating `session.by_tab`, redrawing every tab in the new global `view_mode`.
- **Shared buffer extmark safety (`lua/ava-review/views/diff/init.lua`, `lua/ava-review/views/threads.lua`):**
  - `is_buffer_drawn(session, buf)` checks `tab_session.diff.applied` across **all** sibling tabs in `core_mod.list_tabs(session)` (not just `session.diff.applied`). Switching Tab 1 away from `foo.rs` clears Tab 1's window state (`saved_signcolumn`, split `base_win`, `diffoff`), but leaves buffer-level extmarks (`ava-review-diff`, `ava-review-diff-contrast`, `ava-review-threads`, `ava-review-local-anchors`) intact whenever Tab 2 still displays `foo.rs`.
  - `BufWritePost` is attached **once per `ReviewCore`** (not once per tab) so saving a changed file sends a single `updateLocalAnchors` RPC, then refreshes `buf`'s unified overlays across all sibling tabs showing `buf` (collecting all matching `{ tab_session, win }` pairs across `core.tabs`, clearing `applied[win]` for all of them first, then calling `diff.apply` on each valid window so every tab redraws cleanly) and calls `stream.refresh(tab_session, true)` across all sibling tabs.
  - Because `buf_threads` and `local_anchor_marks` are shared on `core`, `gt`, `]t`, `[t`, and `collect_shifted_local_anchors` always read the latest marks regardless of which tab opened the buffer first.
  - `diff.redraw_threads(session)` / `diff.apply(session, win)` already validate `is_current(tab_session, win, record)` per tab window, so unified and split windows update cleanly per tab.

### 4. Tab Lifecycle, Closing, Crash Recovery, and Reuse

- **Closing a tab (`forget_tab` vs `shutdown_core`):**
  - Closing via `:tabclose` (`TabClosed`) or `:AvaReview close` (`close_current`) runs `forget_tab(tab_session, close_tab)`:
    1. Marks `tab_session.closing = true` and cancels `tab_session`'s local progress handles (`progress.cancel_all(tab_session)` without cancelling `core.stream_progress_handle` unless shutting down core).
    2. Removes `M.by_tab[tab_session.tab]` and `core.tabs[tab_session.tab]`.
    3. Closes `tab_session`'s local views: `conversation`, `popup`, `compose`, `submit`, `agent` (stops only THAT tab's agent terminal job), `loading`, `stream`, `diff.detach(tab_session)`, `layout.detach(tab_session)`, and `panel.close(tab_session)`.
    4. If `close_tab` is true (or `not core.ready`) and `#vim.api.nvim_list_tabpages() > 1`, closes `tab_session.tab` and wipes its `placeholder_buf`.
    5. If `next(core.tabs) == nil` (last tab for this review closed): runs `shutdown_core(core)`: sets `core.closing = true`, cancels `core.stream_progress_handle`, deletes `core.buf_write_group`, sends `"shutdown"` to `core.client`, and stops `core.client`.
- **`VimLeavePre`:** Deduplicates by `core` and stops each live `core.client` once.
- **Engine crash recovery (`lua/ava-review/session/crash.lua`, `engine.lua`):**
  - `on_exit` operates on `core` (checking whether `core` still has at least one valid registered tab in `M.by_tab`).
  - Startup failure (`not core.ready`): forgets all tabs attached to `core` and reports the error once.
  - Mid-review crash (`core.ready`): restarts `core.client` once; on second crash or failed restart handshake, sets `core.is_read_only = true`, sets `core.view.isReadOnly = true`, renders every sibling tab's panel with `[read-only]`, and emits the error once.
- **`:AvaReview open <n>` and `:AvaReview local` reuse:**
  - If the current tab already belongs to the target PR or canonical worktree, stay on the current tab.
  - Otherwise, switch to a valid tab for that PR/worktree (preferring the most recently visited tab of that review if tracked, else the first valid tab).
  - For `:AvaReview local` mismatch notices, stay on the found tab and display the existing mismatch info notice as today.

### 5. `:tabnew` Interception and Exact Tab Cloning (`lua/ava-review/session/clone.lua`)

Create a dedicated module `lua/ava-review/session/clone.lua` wired into `ava-review-session` autocmds:

- **Internal `:tabnew` suppression:**
  - Provide `session.with_internal_tabnew(fn)` using a ref-counted guard (`internal_tabnew_depth`) with `pcall` cleanup so internal `vim.cmd("tabnew")` calls in `session/init.lua`, `session/open.lua`, `session/open_local.lua`, `agent/window.lua` (`agent_direction = "tab"`), and `clone.lua` itself never trigger automatic `:tabnew` interception.
- **Autocmd tracking (`TabLeave`, `TabNew`, `TabEnter`, `TabNewEntered`):**
  - On `TabLeave`: if `internal_tabnew_depth == 0`, inspect the leaving tab (`source_tab = vim.api.nvim_get_current_tabpage()`). If `M.by_tab[source_tab]` is a valid, ready, non-closing Ava Review tab, capture a complete `source_snapshot` (see below) into `last_leave_snapshot`. Otherwise clear `last_leave_snapshot`.
  - On `TabNew`: if `internal_tabnew_depth == 0` and `last_leave_snapshot` is set for a still-valid `source_session`, pin `pending_clone_by_tab[vim.api.nvim_get_current_tabpage()] = last_leave_snapshot`. Clear `last_leave_snapshot`.
  - On `TabEnter`: if no `pending_clone_by_tab` exists for the entered tab, clear `last_leave_snapshot` (prevents normal `gt` tab switches from carrying stale snapshots).
  - On `TabNewEntered`: look up and remove `snapshot = pending_clone_by_tab[new_tab]`. If `snapshot` is absent, or `internal_tabnew_depth > 0`, or `new_tab` is already registered in `M.by_tab`, or `snapshot.source_session` is closing/invalid, do nothing.
  - **`<C-w>T` breakout guard:** Before cloning, inspect the new tab's initial buffer (`initial_buf`). If `initial_buf` equals `snapshot.source_agent_buf` and `snapshot.source_tab` no longer contains any window displaying `snapshot.source_agent_buf` (the agent terminal window was moved out via `<C-w>T`), abort cloning so agent tab-breakout works untouched. Apply the same moved-window check for `snapshot.source_panel_buf`.
- **Source tab snapshot (`capture_tab_snapshot(source_session)`):**
  - Captures before leaving `source_tab`:
    - `source_session`, `source_tab`, `source_win` (non-floating fallback if cursor was in a float).
    - **Panel state:** `panel_open = panel.is_open(source_session)`, `panel_width` (current window width when `panel_open` and another window exists in the tab), `panel_cursor`, `panel_view` (`winsaveview`), `panel_hide_viewed = source_session.panel_hide_viewed == true`, `source_panel_buf`.
    - **Agent state:** Check whether `source_session.agent` has a visible window **in `source_tab`** (`vim.api.nvim_win_get_tabpage(win) == source_tab`, covering vertical splits, horizontal splits, and floats; an agent hidden in the background or broken out into another tab is **not** open in `source_tab`). Capture `agent_open`, `agent_kind` (`source_session.agent.kind`), `agent_direction` (`"float"` if floating, `"vertical"` if `vim.w[win].ava_review_agent_vertical`, else `"horizontal"`), `agent_width` (when vertical and editor exists), `agent_height` (when horizontal), and `source_agent_buf`.
    - **Editor layout tree:** Recursively walk `vim.fn.winlayout(source_tab)` and filter out floating windows and side windows (`main_window.is_side(source_session, win)`, which excludes the sidebar panel, agent split, split-diff `base_win`, and stream `left_win`), collapsing single-child `row`/`col` wrappers:
      - Each retained leaf records:
        - `kind`: `"stream"` (`buf == source.stream.buffers.main`), `"conversation"` (`buf == source.conversation.buf`), `"deleted"` (`vim.b[buf].ava_review_deleted_path` set), or `"file"` (any other buffer).
        - `buf` (for `"file"`), `path` (for `"deleted"`), `view` (`winsaveview`), `cursor` (`nvim_win_get_cursor`), `width`, `height`, `is_focused` (true if `win == source_win`, or if `source_win` was that leaf's split-diff `base_win` or stream `left_win`).
      - If `source_tab` had no non-side editor window (e.g. only sidebar + agent), `editor_layout` is `nil`.
    - **Focus role:** `"panel"` if `source_win == source_session.panel.win`, `"agent"` if `source_win == agent_win` (including a floating agent window), else `"editor"` (or `"panel"` if no editor is open). Transient floating modals (`popup`, `compose`, `submit`, `cheatsheet`, `confirm`) are never duplicated into the new tab; if focus was inside one when `:tabnew` ran, `focus_role` falls back to `"editor"` (targeting `source_session.last_editor_win` or the first editor leaf) or `"panel"` when no editor is open.
- **Classifying the new tab's initial buffer on `TabNewEntered`:**
  - **Bare `:tabnew`:** `initial_buf` is a clean, empty unnamed buffer -> clone `snapshot.editor_layout` (or no editor if `snapshot.editor_layout == nil`).
  - **`:tab split` on a Jpr UI/side buffer:** `initial_buf` is the source tab's panel buffer, stream main/left buffer, conversation buffer, agent buffer, or a `ava_review_base_path` buffer -> treat as bare `:tabnew` and clone `snapshot.editor_layout` (so raw internal UI buffers are never duplicated into an editor pane).
  - **`:tabnew <file>` or `:tab split` on a real file buffer:** `initial_buf` is a real file/named buffer -> keep `initial_buf` (with its cursor/view) as the single editor pane, and wrap it with the cloned Jpr review chrome (worktree `tcd`, sidebar if open, fresh agent session if open, diff applied if changed file).
- **Cloning execution (`clone_into_tab(new_tab, snapshot, override_target)`):**
  - Used by both `TabNewEntered` (with `override_target = nil` or explicit buffer) and sidebar `<C-t>` (with `override_target = { kind = "file" | "summary" | "conversation", path? }`).
  - Steps inside `new_tab`:
    1. Run `pcall(vim.cmd.tcd, vim.fn.fnameescape(core.worktree))` so the new tab shares the review worktree cwd.
    2. Create `new_session = core_mod.create_tab_session(core, new_tab, { is_cloned = true, panel_hide_viewed = snapshot.panel_hide_viewed, pending_clone_widths = { panel = snapshot.panel_width, agent = snapshot.agent_width, awaiting_agent = snapshot.agent_open == true } })` with `stream_opened = true`.
    3. Register `M.by_tab[new_tab] = new_session` and `core.tabs[new_tab] = new_session`, attach `diff.attach(new_session)` and `layout.attach(new_session)`.
    4. **Reconstruct editor area** inside the initial window (before opening sidebars, or open sidebar left and reconstruct editor right):
       - If `override_target` is given (from `<C-t>`): open that file (`main_window.edit`), summary (`conversation.show(..., { target = "summary" })`), or conversation (`conversation.show(..., { target = "conversation" })`) in the main window.
       - Else if keeping an explicit `:tabnew <file>` buffer: keep that window/buffer, bind session/tab-aware keys, and let `diff.reconcile(new_session)` apply diff overlays/split.
       - Else if `snapshot.editor_layout` is non-nil: recursively reconstruct the `row`/`col` split tree starting from the initial window:
         - For `"file"` leaves: set buffer `leaf.buf`, restore `leaf.view`, bind session keys (`ava-review.bind_session_keys`).
         - For `"deleted"` leaves: open via `main_window.edit(new_session, win, leaf.path)` and restore `leaf.view`.
         - For `"stream"` leaves: if `core.last_stream` matches the current stream key, call `stream.draw(new_session, core.last_stream.data, { win = win, key = core.last_stream.key, after_draw = restore_view })` immediately; otherwise call `stream.show(new_session, { win = win, after_draw = restore_view })`.
         - For `"conversation"` leaves: open via `conversation.show(new_session, { win = win, initial_threads = snapshot.conversation_threads, restore_view = leaf.view })`.
         - Reapply leaf split dimensions (`nvim_win_set_width` / `nvim_win_set_height` best-effort) when multiple editor leaves exist.
         - Set `new_session.last_editor_win` to the focused editor leaf (or first editor leaf).
       - Else (`snapshot.editor_layout == nil`, source tab had no editor): mark the initial placeholder window to be closed once sidebar and/or agent window is open so the new tab ends with the exact same no-editor layout!
    5. **Open diff sidebar (if `snapshot.panel_open`):**
       - Call `panel.open(new_session, { width = snapshot.panel_width })` (leaving focus controlled by step 8), restore `snapshot.panel_cursor` and `snapshot.panel_view`.
       - Close the initial empty placeholder window if `snapshot.editor_layout == nil` and `override_target == nil`.
    6. **Apply diffs:** Call `diff.reconcile(new_session)` so every changed file window in `new_tab` gets its unified overlay or split `base_win` immediately.
    7. **Open fresh agent panel (if `snapshot.agent_open`):**
       - Call `agent.ensure_open(new_session, nil, { agent_kind = snapshot.agent_kind, focus = (not override_target and snapshot.focus_role == "agent"), fresh = true, direction = snapshot.agent_direction, width = snapshot.agent_width, height = snapshot.agent_height })`.
       - Because `fresh = true`, `prepareAgentLaunch` returns a brand-new UUID (`isResume = false`) and the shared `AVA_REVIEW_SOCKET`.
    8. **Restore focus and wipe unused placeholder:**
       - If `override_target` is set (`<C-t>`): focus the newly opened editor window.
       - Else if `snapshot.focus_role == "panel"` and `panel.is_open(new_session)`: focus `new_session.panel.win`.
       - Else if `snapshot.focus_role == "editor"` and `focused_editor_win` is valid: focus `focused_editor_win`.
       - (If `snapshot.focus_role == "agent"`, `agent.ensure_open` focuses the agent terminal as soon as it spawns.)
       - Wipe the unused initial empty placeholder buffer if no window displays it.
       - Run `layout.reconcile(new_session, { force = true })` (respecting `new_session.pending_clone_widths`).

- **Tab-local width preservation (`lua/ava-review/views/layout.lua`):**
  - During cloning, `new_session` stores a tab-local `pending_clone_widths = { panel = snapshot.panel_width, agent = snapshot.agent_width, awaiting_agent = snapshot.agent_open == true }`.
  - While `pending_clone_widths` is present, `layout.reconcile` uses `pending_clone_widths.panel or config.panel_width` and `pending_clone_widths.agent or agent_window.get_vertical_width(config, vim.o.columns)` (still clamped safely against `vim.o.columns` via `compute_layout_widths`).
  - Once the cloned layout settles (immediately when `awaiting_agent == false`, or after the async cloned agent window spawns and reconciles, or if the agent spawn fails/cancels, or on an explicit `panel.toggle` / `agent.toggle`), `pending_clone_widths` is cleared.
  - After cloning settles, `layout.lua`'s existing topology-key behavior preserves manual resizes independently per tab while topology is unchanged, and explicit `gP` sidebar toggle-reopen continues returning to `config.panel_width` (matching existing `tests/lua/layout_and_panel_toggle_spec.lua`).

### 6. Per-Tab Agent Session Isolation (`lua/ava-review/agent/`)

- **`agent.ensure_open(session, on_ready, opts_or_kind)`:**
  - Accepts optional fields `fresh` (boolean), `direction` (override direction when cloning), `width` (vertical width), and `height` (horizontal height).
  - Determines `should_request_fresh`:
    - `true` if `opts.fresh == true`, OR `session.is_cloned == true`, OR (`session.core ~= nil` and `session.core.primary_agent_tab ~= nil` and `session.core.primary_agent_tab ~= session.tab`).
    - When `false` and `session.core ~= nil`: claims `session.core.primary_agent_tab = session.tab` so no sibling tab can later resume the primary tab's session.
  - Sends `prepareAgentLaunch` with `{ agent = selected_agent }` when `not should_request_fresh`, or `{ agent = selected_agent, fresh = true }` when `should_request_fresh`.
  - Hiding (`ga` / `:q`) and reopening (`ga`) within the same tab reuses that tab's live terminal buffer (`terminal.has_live_agent(session)`), completely independent of other tabs.
  - If a secondary tab's agent process exits and the user presses `ga` again in that tab, `should_request_fresh` is still `true`, so it spawns a clean new session without touching Tab 1's session.
  - `gS` (`:AvaReview send`) and `:AvaReview prepass` run on `session.current()`, delivering prompts to the current tab's agent terminal. Because every tab's agent receives `AVA_REVIEW_SOCKET` from the single shared engine, replies via `ava-review reply` and findings via `ava-review prepass-write` update all review tabs immediately.
  - Fix `commands.lua:find_agent_session` so pressing `ga` from inside an agent terminal always matches the `TabSession` owning that terminal buffer (`candidate.agent.buf == current_buf`).

### 7. Sidebar Open-Target Shortcuts (`<C-t>`, `<C-v>`, `<C-x>`) and Editor Splits

- **Configuration (`lua/ava-review/init.lua`):**
  - Add three configurable keys under `M.defaults.keys`:
    - `panel_open_tab = "<C-t>"`
    - `panel_open_vsplit = "<C-v>"`
    - `panel_open_split = "<C-x>"`
  - Setting any entry to `false` or `""` disables that binding (matching all other `config.keys` entries).
- **Main editor tracking and split opening (`lua/ava-review/views/main_window.lua`):**
  - Track `session.last_editor_win` on `WinEnter` inside `session.tab` whenever entering a non-side, non-floating window.
  - Update `M.find_existing(session)` to prefer `session.last_editor_win` when it is still a valid non-side, non-floating window in `session.tab`, falling back to the first non-side, non-floating window in `session.tab`.
  - Add `M.validate_worktree_path(session, path)` returning `full_path` or `nil, error_message` so callers can validate before creating any split window or new tab.
  - Add `M.open_split(session, direction)` (`direction`: `"vertical"` | `"horizontal"`):
    - Finds `anchor_win = M.find_existing(session)`.
    - If `anchor_win == nil` (editor is closed): falls back to `M.find(session)` (opens the main editor window beside the sidebar and reconciles layout).
    - Otherwise creates a scratch placeholder buffer (`bufhidden = "wipe"`) and opens a split directly relative to `anchor_win` via `vim.api.nvim_open_win(placeholder, true, { split = direction == "vertical" and "right" or "below", win = anchor_win })`.
      - Using `"right"` for vertical splits and `"below"` for horizontal splits keeps split-diff pairs (`[base | file]`) intact and never wedges a new file between a base diff pane and its file or between the sidebar and the first editor, regardless of the user's `'splitright'` / `'splitbelow'` settings.
    - Updates `session.last_editor_win = win` and returns `win`.
- **Panel open-target actions (`lua/ava-review/views/panel/init.lua`, `lua/ava-review/views/panel/keymaps.lua`):**
  - Generalize `M.open_file_under_cursor(session, opts)` (or add `M.open_under_cursor(session, target_mode)` where `target_mode` is `"current"` | `"tab"` | `"vsplit"` | `"split"`):
    - Inspect row under cursor:
      - **Directory or non-selectable row:** no-op for `"tab"`, `"vsplit"`, `"split"`.
      - **File row (`path`):**
        - Validate `main_window.validate_worktree_path(session, path)` first; if refused, show the error and return without creating a tab or split.
        - `"current"`: `main_window.edit(session, main_window.find(session), path)`.
        - `"vsplit"` / `"split"`: `local win = main_window.open_split(session, direction)` then `main_window.edit(session, win, path)`.
        - `"tab"`: `require("ava-review.session.clone").open_in_new_tab(session, { kind = "file", path = path })` (creates a new tab inside `with_internal_tabnew`, mirrors `:tabnew` including sidebar state and a fresh agent session if open in the source tab, and opens `path` focused in the new tab's main editor).
      - **Diff summary row (`summary_line`) or PR conversation row (`conversation_line`):**
        - `"current"`: existing `summary_current()` / `conversation_current()`.
        - `"vsplit"` / `"split"`: `local win = main_window.open_split(session, direction)` then `conversation.show(session, { target = target, win = win })`.
        - `"tab"`: `require("ava-review.session.clone").open_in_new_tab(session, { kind = target })`.
  - In `lua/ava-review/views/conversation/init.lua`: support optional `opts.win` on `M.show(session, opts)`, and only call `stream_view.close_left_window(session)` when `target_win` was actually displaying `session.stream.buffers.main` (so opening conversation in a split alongside an open stream preserves the stream's split left pane).
  - In `lua/ava-review/views/stream/init.lua`: support optional `opts.win` on `M.show` / `M.draw` / `M.place` so cloning a tab showing the stream inside a split layout places the stream into the exact cloned editor pane.
  - In `lua/ava-review/views/panel/navigation.lua`: update `advance_after_viewed` to accept optional `opts.target_win` (passed by `gv` in a specific editor window so `gv` advances the window the user is actually editing when multiple splits are open).
  - Bind `keys.panel_open_tab`, `keys.panel_open_vsplit`, and `keys.panel_open_split` as buffer-local Normal-mode mappings in `lua/ava-review/views/panel/keymaps.lua`.
- **Cheatsheet and docs:**
  - Update `lua/ava-review/views/cheatsheet.lua` under "PR Sidebar Panel" to display the live `panel_open_tab`, `panel_open_vsplit`, and `panel_open_split` bindings.
  - Update `docs/architecture.md`, `docs/protocol.md`, `docs/decisions.md`, and `README.md` to document multi-tab review sessions, `:tabnew` duplication, per-tab fresh agent sessions, protocol v14 `prepareAgentLaunch.fresh`, and the new sidebar shortcuts.

## Calls Made by Author (Review While Reading)

- **Diff mode (`unified`/`split`) and `:AvaReview expand` stay synced across tabs:** Because Neovim shares buffer extmarks across tabs viewing the same file buffer, differing unified/split or expanded-thread modes on two tabs viewing the same file would visually collide; keeping them synced matches existing global persistence and avoids buffer-extmark conflicts.
- **Auto-advance on `v`/`gv` stays tab-local:** Marking a file viewed only advances the editor in the tab where the action was triggered, leaving sibling tabs on whatever files they are viewing.
- **Explicit `:tabnew <file>` wraps the requested file in cloned review chrome:** Bare `:tabnew` duplicates the source editor layout, while `:tabnew path` keeps the newly opened file in the editor and clones the review sidebar/agent around it.
- **`<C-w>T` breakout of an agent terminal is preserved:** Moving an agent terminal window out to its own tab via `<C-w>T` does not trigger review cloning.
- **Vertical/horizontal splits from the sidebar always open `"right"` / `"below"`:** Keeps split-diff `[base | file]` pairs adjacent regardless of user `'splitright'` / `'splitbelow'` settings.
- **Secondary tabs that restart an exited agent get a fresh session again:** Hiding/reopening via `ga` keeps the live tab agent running; if the process exits and is restarted in a secondary tab, it launches a clean fresh session rather than touching the primary persisted session ID.

## Left to the Builder

- Exact helper decomposition and internal function names inside `lua/ava-review/session/core.lua` and `lua/ava-review/session/clone.lua` (respecting the `<= 45` lines per function guideline and existing naming conventions).
- Exact structure of Rust unit/RPC tests (in `review-core` and `review-rpc`) and headless Neovim specs (covering `:tabnew` from every panel, multi-tab review-state sync for viewed/collapsed/comments, independent files/widths/`u` filter, fresh agent sessions, shared buffer extmark retention, `:tabclose` / `:AvaReview close` engine refcounting, `<C-w>T` breakout guard, and `<C-t>` / `<C-v>` / `<C-x>` on files, summary, conversation, directories, closed editor, and split diff mode).
- Exact `pending_clone_widths` cleanup edge cases (e.g. clearing if an async agent spawn fails or is cancelled mid-clone) in `lua/ava-review/views/layout.lua`.
