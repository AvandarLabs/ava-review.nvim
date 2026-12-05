# Multi-Tab Review Sessions and Sidebar Open-Target Shortcuts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Duplicate active Ava Review tabs on `:tabnew` with independent tab layouts and fresh per-tab coding-agent sessions while sharing one live engine and synced review state, and add `<C-t>`, `<C-v>`, and `<C-x>` open-target shortcuts in the diff sidebar.

**Architecture:** Extract engine ownership and review-scoped state (`client`, `view`, `worktree`, `threads_expanded`, `buf_threads`, `local_anchor_marks`, single `BufWritePost` hook) into a shared `ReviewCore` referenced by per-tab `TabSession` facades in `session.by_tab[tab]`. Add an optional `fresh?: boolean` param to `prepareAgentLaunch` in Rust (protocol `13 -> 14`) so cloned and secondary tabs always allocate fresh RFC 4122 v4 agent UUIDs on the same `AVA_REVIEW_SOCKET` without touching the persisted primary session, and hook Neovim's `TabLeave`/`TabNew`/`TabNewEntered` plus sidebar panel keymaps onto one shared tab-cloning helper.

**Tech Stack:** Rust (edition 2024: `review-core`, `review-rpc`), Neovim 0.11 Lua (`lua/ava-review/`), headless Neovim Lua specs (`scripts/test-lua.sh`), `just check`.

**Spec:** `docs/superpowers/specs/2026-12-03-multi-tab-review-and-panel-splits-design.md`

## Global Constraints

- **Dependency rule:** Generic crates (`crates/review-*`) never depend on Neovim, Lua, `cli-tui`, or any frontend crate (`cargo test -p ava-review --test dependency_rule`).
- **Protocol lockstep:** Bump `PROTOCOL_VERSION` from `13` to `14` across `crates/review-rpc/src/protocol.rs`, `lua/ava-review/rpc.lua`, `tests/lua/fixtures/fake_engine.sh`, and `docs/protocol.md`.
- **View API stability:** Existing Lua view modules keep their single-tab `(session)` interface; plain-table test doubles without `session.core` continue working.
- **Function length & naming:** Keep functions <= 45 lines; follow `create*`, `build*`, `*From*`, `*To*` naming conventions; document exported interfaces; zero `unsafe` in Rust; clippy pedantic + nursery clean (`-D warnings`).
- **Path safety:** Validate worktree-relative paths before opening any split window or new tab from the sidebar.
- **Copy style:** No em dashes anywhere in code comments, strings, or documentation.

## Review Focus

- **Original tab closes first:** Closing Tab 1 while Tab 2 stays open must keep live sync notifications, `BufWritePost` anchor updates, and crash recovery working in Tab 2 (`Task 2`, `Task 3`).
- **Split-diff adjacency with `splitright = false`:** Pressing `<C-v>` or `<C-x>` in the sidebar while in `split` diff mode with `vim.o.splitright = false` and `vim.o.splitbelow = false` must open `"right"`/`"below"` without wedging the new file between a split diff's base and file panes (`Task 5`).
- **Invalid sidebar targets leave no stray windows or tabs:** Pressing `<C-t>`, `<C-v>`, or `<C-x>` on a directory row, filter pill, or worktree-escaping path (`../outside.txt`) must not create an empty split or tab (`Task 5`).
- **Transient floats and hidden agents on `:tabnew`:** Running `:tabnew` while focused in a thread popup/cheatsheet must not clone the modal (focus falls back to editor/panel), and a hidden background agent (running job, closed window) must not open an agent window in the new tab (`Task 4`).
- **Secondary tab launches agent before primary tab:** Opening an agent in a cloned tab before Tab 1 ever opens one must send `fresh = true`, leave `session.json`'s `agentSessionId` untouched, and give Tab 1 and Tab 2 distinct UUIDs (`Task 1`, `Task 3`).

## File Structure

- **Rust engine & protocol:**
  - Modify: `crates/review-core/src/session/agent_loop.rs`, `crates/review-core/src/session/agent_loop/tests.rs`
  - Modify: `crates/review-rpc/src/params.rs`, `crates/review-rpc/src/server/agent.rs`, `crates/review-rpc/src/protocol.rs`
  - Modify: `crates/review-rpc/tests/rpc.rs`, `crates/review-rpc/tests/serve.rs`, `crates/review-rpc/tests/serve/refresh_worktree.rs`
- **Lua RPC & test fixture:**
  - Modify: `lua/ava-review/rpc.lua`, `tests/lua/fixtures/fake_engine.sh`
- **Lua shared session core & event fan-out:**
  - Create: `lua/ava-review/session/core.lua`
  - Modify: `lua/ava-review/session/init.lua`, `lua/ava-review/session/engine.lua`, `lua/ava-review/session/events.lua`, `lua/ava-review/session/crash.lua`, `lua/ava-review/session/commands.lua`, `lua/ava-review/session/comments.lua`, `lua/ava-review/session/open.lua`, `lua/ava-review/session/open_local.lua`, `lua/ava-review/session/progress.lua`
  - Create: `tests/lua/multi_tab_sync_spec.lua`
- **Lua shared buffer safety & per-tab fresh agent isolation:**
  - Modify: `lua/ava-review/views/diff/init.lua`, `lua/ava-review/agent/init.lua`, `lua/ava-review/agent/terminal.lua`, `lua/ava-review/agent/window.lua`
  - Create: `tests/lua/multi_tab_buffers_and_agent_spec.lua`
- **Lua `:tabnew` cloning & width preservation:**
  - Create: `lua/ava-review/session/clone.lua`
  - Modify: `lua/ava-review/views/layout.lua`, `lua/ava-review/views/panel/init.lua`, `lua/ava-review/views/stream/init.lua`, `lua/ava-review/views/conversation/init.lua`
  - Create: `tests/lua/multi_tab_clone_spec.lua`
- **Lua sidebar open-target shortcuts, cheatsheet, and docs:**
  - Modify: `lua/ava-review/init.lua`, `lua/ava-review/views/main_window.lua`, `lua/ava-review/views/panel/init.lua`, `lua/ava-review/views/panel/keymaps.lua`, `lua/ava-review/views/panel/navigation.lua`, `lua/ava-review/views/cheatsheet.lua`
  - Modify: `tests/lua/cheatsheet_spec.lua`, `docs/protocol.md`, `docs/architecture.md`, `docs/decisions.md`, `README.md`
  - Create: `tests/lua/panel_open_targets_spec.lua`

---

### Task 1: Engine Fresh Agent Session Launch and Protocol v14

help-me-pick: implement L1 (hours=1.0 cause=known material=familiar stakes=moderate verified=yes)

**Files:**
- Modify: `crates/review-core/src/session/agent_loop.rs:20-63`
- Modify: `crates/review-core/src/session/agent_loop/tests.rs`
- Modify: `crates/review-rpc/src/params.rs:38-45`
- Modify: `crates/review-rpc/src/server/agent.rs:35-40`
- Modify: `crates/review-rpc/src/protocol.rs:5-6`
- Modify: `crates/review-rpc/tests/rpc.rs`, `crates/review-rpc/tests/serve.rs:24,156`, `crates/review-rpc/tests/serve/refresh_worktree.rs:54`
- Modify: `lua/ava-review/rpc.lua:6`
- Modify: `tests/lua/fixtures/fake_engine.sh:61,119-120`

**Interfaces:**
- Consumes: `build_uuid_v4_from_seed`, `seed_from_local_context`, `AgentLaunchPlan` in `crates/review-core`.
- Produces:
  - Rust: `ReviewSession::prepare_agent_launch_fresh(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan>`
  - Rust RPC: `get_optional_bool_from_params(params: &Value, name: &str) -> Result<Option<bool>, RpcError>`
  - Wire protocol (`PROTOCOL_VERSION = 14`): `prepareAgentLaunch` accepts `{ "agent"?: "claude" | "codex" | null, "fresh"?: boolean | null }` and returns `AgentLaunchPlan` (`isResume = false`, distinct v4 UUID, live `socket`, without modifying persisted `session.agent_session_id` or `session.agent_kind` when `fresh = true`).
  - Fixture: `fake_engine.sh` reports protocol `14` by default and returns monotonically distinct UUIDs with `"isResume":false` when `prepareAgentLaunch` receives `"fresh":true`.

- [ ] **Step 1: Write failing Rust unit tests for `prepare_agent_launch_fresh` and RPC `fresh` param**

In `crates/review-core/src/session/agent_loop/tests.rs`, add tests:
```rust
#[test]
fn prepare_agent_launch_fresh_allocates_distinct_uuids_without_touching_primary_session() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_synced();
    session
        .record_daemon_with_socket(4242, "/tmp/wt", Some("/tmp/jpr.sock"))
        .unwrap();

    // Fresh launch before any primary launch leaves persisted primary session unset.
    let before_primary = session.prepare_agent_launch_fresh(AgentKind::Claude).unwrap();
    assert!(!before_primary.is_resume);
    assert_eq!(before_primary.kind, AgentKind::Claude);
    assert_eq!(before_primary.socket.as_deref(), Some("/tmp/jpr.sock"));
    assert_rfc4122_v4_uuid(&before_primary.session_id);
    assert!(fakes.store.saved().session.agent_session_id.is_none());
    assert!(fakes.store.saved().session.agent_kind.is_none());

    // Primary launch still starts fresh and persists its own distinct ID.
    let primary = session.prepare_agent_launch(AgentKind::Claude).unwrap();
    assert!(!primary.is_resume);
    assert_ne!(primary.session_id, before_primary.session_id);
    assert_eq!(
        fakes.store.saved().session.agent_session_id.as_deref(),
        Some(primary.session_id.as_str())
    );

    // Subsequent fresh launch never resumes or overwrites the persisted primary ID.
    let second_fresh = session.prepare_agent_launch_fresh(AgentKind::Codex).unwrap();
    assert!(!second_fresh.is_resume);
    assert_eq!(second_fresh.kind, AgentKind::Codex);
    assert_ne!(second_fresh.session_id, primary.session_id);
    assert_ne!(second_fresh.session_id, before_primary.session_id);
    assert_rfc4122_v4_uuid(&second_fresh.session_id);
    assert_eq!(
        fakes.store.saved().session.agent_session_id.as_deref(),
        Some(primary.session_id.as_str())
    );
    assert_eq!(fakes.store.saved().session.agent_kind, Some(AgentKind::Claude));
}

#[test]
fn prepare_agent_launch_fresh_rolls_back_on_save_failure() {
    let fakes = Fakes::new(100);
    let mut session = fakes.open_synced();
    let initial_next_id = session.saved.local.next_local_id;
    fakes.store.fail_saves_with(Some("disk full"));
    assert!(session.prepare_agent_launch_fresh(AgentKind::Claude).is_err());
    assert_eq!(session.saved.local.next_local_id, initial_next_id);
}
```
In `crates/review-rpc/tests/rpc.rs`, add a test verifying `prepareAgentLaunch` with `{"agent":"claude"}` (primary), `{"agent":"claude","fresh":true}` (distinct ID, `isResume: false`), `{"agent":"claude","fresh":false}` (resumes primary, `isResume: true`), and `{"agent":"claude","fresh":"yes"}` (returns `RpcError::INVALID_PARAMS`, `-32602`).

- [ ] **Step 2: Run Rust tests to verify they fail**

Run: `cargo test -p review-core prepare_agent_launch_fresh && cargo test -p review-rpc prepare_agent_launch`
Expected: FAIL because `prepare_agent_launch_fresh` does not exist yet.

- [ ] **Step 3: Implement `prepare_agent_launch_fresh`, RPC param handling, and protocol v14 lockstep**

1. In `crates/review-core/src/session/agent_loop.rs`:
   - Extract private `allocate_agent_session_id(&self, next_local_id: u64) -> String` shared by `prepare_agent_launch` and `prepare_agent_launch_fresh`.
   - Implement `pub fn prepare_agent_launch_fresh(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan>`: clone `self.saved`, increment `updated_saved.local.next_local_id += 1`, build UUID, save `updated_saved` without modifying `updated_saved.session.agent_session_id` or `agent_kind`, commit `self.saved = updated_saved`, return `AgentLaunchPlan` with `is_resume: false`.
2. In `crates/review-rpc/src/params.rs`:
   - Add `pub fn get_optional_bool_from_params(params: &Value, name: &str) -> Result<Option<bool>, RpcError>` using `ensure_object_or_null(params)?`, matching `None | Some(Value::Null) => Ok(None)`, `Some(value) => value.as_bool().map(Some)...`.
3. In `crates/review-rpc/src/server/agent.rs`:
   - In `"prepareAgentLaunch"`, read `is_fresh = get_optional_bool_from_params(params, "fresh")?.unwrap_or(false)` and call `prepare_agent_launch_fresh(kind)` when `is_fresh` else `prepare_agent_launch(kind)`.
4. Bump `PROTOCOL_VERSION` from `13` to `14` in `crates/review-rpc/src/protocol.rs`, update expected protocol version `14` in `crates/review-rpc/tests/serve.rs` and `crates/review-rpc/tests/serve/refresh_worktree.rs`.
5. Bump `M.PROTOCOL_VERSION = 14` in `lua/ava-review/rpc.lua` and default `${FAKE_ENGINE_PROTOCOL:-14}` in `tests/lua/fixtures/fake_engine.sh`. In `fake_engine.sh`, maintain a `fresh_agent_seq=1` counter: when `prepareAgentLaunch` contains `"fresh":true`, increment `fresh_agent_seq` and emit `"sessionId":"00000000-0000-4000-8000-0000000000$(printf '%02d' "$fresh_agent_seq")","isResume":false`.

- [ ] **Step 4: Run Rust tests, clippy, and Lua `rpc_spec` to verify pass**

Run:
```sh
cargo test --workspace --all-features
cargo clippy --workspace --all-targets --all-features -- -D warnings
XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/rpc_spec.lua
```
Expected: All Rust tests pass, clippy clean, `rpc_spec` passes.

- [ ] **Step 5: Commit Task 1**

```sh
git add crates/ lua/ava-review/rpc.lua tests/lua/fixtures/fake_engine.sh
git commit -m "feat(rpc): add fresh prepareAgentLaunch mode and bump protocol to v14"
```

---

### Task 2: Shared `ReviewCore`, `TabSession` Facade, Multi-Tab Lifecycle, and Event Fan-Out

help-me-pick: implement L2 (hours=2.0 cause=known material=familiar stakes=high verified=yes)

**Files:**
- Create: `lua/ava-review/session/core.lua`
- Modify: `lua/ava-review/session/init.lua`
- Modify: `lua/ava-review/session/engine.lua`
- Modify: `lua/ava-review/session/events.lua`
- Modify: `lua/ava-review/session/crash.lua`
- Modify: `lua/ava-review/session/commands.lua`
- Modify: `lua/ava-review/session/comments.lua`
- Modify: `lua/ava-review/session/open.lua`
- Modify: `lua/ava-review/session/open_local.lua`
- Modify: `lua/ava-review/session/progress.lua`
- Create: `tests/lua/multi_tab_sync_spec.lua`

**Interfaces:**
- Consumes: Task 1 protocol v14 (`lua/ava-review/rpc.lua`, `fake_engine.sh`).
- Produces (`lua/ava-review/session/core.lua`):
  - `M.SHARED_CORE_KEYS`: allowlist set of review-wide keys (`client`, `view`, `worktree`, `mode`, `number`, `repo`, `branch`, `base_ref`, `ready`, `is_read_only`, `has_restarted`, `threads_expanded`, `buf_threads`, `local_anchor_marks`, `checkout_branch`, `checkout_branch_known`, `stream_progress_handle`, `last_stream`).
  - `M.create_core(fields) -> ReviewCore`: allocates monotonic `core.id`, `core.tabs = {}`, `core.buf_threads = {}`, `core.local_anchor_marks = {}`, `core.primary_agent_tab = nil`, `core.threads_expanded = false`.
  - `M.create_tab_session(core, tab, opts) -> TabSession`: creates a tab-local facade with metatable proxying `SHARED_CORE_KEYS` to `core`, attaching `core.tabs[tab] = tab_session`. `opts` accepts `is_cloned`, `panel_hide_viewed`, `pending_clone_widths`, `stream_opened`, `placeholder_buf`, `loading`, `pending_key`.
  - `M.list_tabs(session_or_core) -> TabSession[]`: returns valid, non-closing sibling `TabSession`s in deterministic tab order (falls back to `{ session }` for plain-table test doubles).
  - `M.find_preferred_tab(session_or_core) -> TabSession|nil`: returns current tab's session if it belongs to `core`, else first valid non-closing tab in `core.tabs`.
  - `M.detach_tab(core, tab) -> boolean`: removes `tab` from `core.tabs` and returns whether `core` has zero remaining live tabs.
  - `M.is_same_review(first, second) -> boolean`: true when both share the same non-nil `core`, or match `(number, repo)` when `core` is absent.
- Produces (`lua/ava-review/session/init.lua`):
  - `M.attach_tab_session(core, tab, opts) -> TabSession` (registers in `M.by_tab[tab]` and attaches `diff` + `layout`).
  - `M.forget_tab(tab_session, close_tab)` (detaches one tab; shuts down `core` engine only on the last tab).

- [ ] **Step 1: Write failing Lua spec `tests/lua/multi_tab_sync_spec.lua`**

Cover these assertions against `fake_engine.sh`:
1. Start a review in Tab 1, attach a second `TabSession` in Tab 2 sharing `tab1.core` (opening `tab2`'s panel via `panel.open`). Verify `tab1.client == tab2.client` (one engine process) and `session.buf_key(tab2) == "7-tab" .. tab2.tab`.
2. Toggle `setViewed` on `README.md` from Tab 1 -> both Tab 1 and Tab 2 panels render `viewed 1/1` (`VIEWED`), while Tab 2's open buffer does NOT auto-advance.
3. Collapse a directory via `setCollapsed` from Tab 1 -> `show_panel_only` updates BOTH Tab 1 and Tab 2 panels without refreshing streams.
4. Post a local comment from Tab 1 -> `threadsChanged` updates `localUnsentCount` in BOTH Tab 1 and Tab 2 panels.
5. Toggle `u` (`panel_hide_viewed`) in Tab 1 -> Tab 1 hides viewed files while Tab 2 still shows all files (independent).
6. Toggle `:AvaReview expand` from Tab 1 -> `tab2.threads_expanded == true`.
7. Emit an `agentReplied` notification on `core` -> both Tab 1 and Tab 2 panels refresh, and `ava-review.notify` listener records **exactly 1** info toast (no duplicate per tab).
8. Close Tab 1 (`:tabclose` or `:AvaReview close`) while Tab 2 stays open -> engine does **NOT** receive `shutdown`, `tab2.client` remains live, and a subsequent `sync` / notification still updates Tab 2 cleanly (Review Focus #1).
9. Crash `core`'s engine twice while two tabs exist -> both tabs' panels show `[read-only]` and only 1 crash-to-read-only error toast fires.
10. Close Tab 2 (last remaining tab) -> engine receives `shutdown` and `session.by_tab` is empty.
11. `:AvaReview open 7` while already in Tab 2 stays in Tab 2; `:AvaReview open 7` from a non-review Tab 3 switches to an existing tab of PR #7.

- [ ] **Step 2: Run spec to verify it fails**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/multi_tab_sync_spec.lua`
Expected: FAIL because `ava-review.session.core` does not exist yet.

- [ ] **Step 3: Implement `lua/ava-review/session/core.lua` and update `lua/ava-review/session/*` for multi-tab fan-out and refcounted shutdown**

1. Create `lua/ava-review/session/core.lua` implementing `SHARED_CORE_KEYS`, `create_core`, `create_tab_session`, `list_tabs`, `find_preferred_tab`, `detach_tab`, `is_same_review`.
2. In `lua/ava-review/session/init.lua`:
   - Update `prepare_session_tab` and `open_local.lua:start_local_session` to construct a `ReviewCore` + initial `TabSession` via `core_mod`.
   - Update `M.buf_key(session)`: when `base_key` is taken by a sibling tab matching `core_mod.is_same_review`, skip `repo_key` and use `base_key .. "-tab" .. tostring(session.tab)`.
   - Split `forget` into `forget_tab(tab_session, close_tab)` and `shutdown_core(core)`:
     - `forget_tab` cancels only `tab_session`'s local progress handles (`progress.cancel_tab(tab_session)`), removes `M.by_tab[tab]` and calls `core_mod.detach_tab(core, tab)`, closes `tab_session`'s local views (`conversation`, `popup`, `compose`, `submit`, `agent`, `loading`, `stream`, `diff.detach`, `layout.detach`, `panel.close`), closes `tab` if `close_tab or not core.ready`, wipes `placeholder_buf`, and invokes `shutdown_core(core)` ONLY when `core` has no remaining live tabs.
     - `shutdown_core(core)` sets `core.closing = true`, cancels `core.stream_progress_handle`, deletes `core.buf_write_group` (if set), sends `"shutdown"`, and stops `core.client`.
   - Update `VimLeavePre` to stop each unique `core.client` once.
   - Update `M.show(session, view)` and `M.show_panel_only(session, view)` to update `core.view` once, run local->PR upgrade once, and fan out panel/stream/diff redraws to every tab in `core_mod.list_tabs(session)`.
   - Expose `M.attach_tab_session(core, tab, opts)` and `M.forget_tab = forget_tab`.
3. In `lua/ava-review/session/engine.lua`:
   - Bind `rpc.start`'s `on_notification` and `on_exit` to `core` (resolving an active tab via `core_mod.find_preferred_tab(core)`), so closing Tab 1 never orphans callbacks while Tab 2 is open.
   - In `fail_handshake`, if `not core.ready`, forget every tab in `core_mod.list_tabs(core)`.
4. In `lua/ava-review/session/events.lua`:
   - Fan out view redraws (`panel.render`, `diff.redraw_threads`, `diff.redraw_all`, `stream.refresh`, `conversation.refresh`, `popup.refresh_open`, `loading.close`) across `core_mod.list_tabs(session)` for `synced`, `threadsChanged`, `filesChanged`, `agentRound`, `agentReplied`, `agentPrepassWritten`, `worktreeStatusChanged`, `headMoved`, and `syncFailed`.
   - Keep toasts, `checktime`, `prompt_conflict_resolution`, and `ava-review.auth.prompt_and_resume` (keyed by `"sync:core-" .. core.id`) single-shot per event.
5. In `lua/ava-review/session/crash.lua`:
   - `transition_to_read_only`: set `core.client = nil`, `core.is_read_only = true`, `core.view.isReadOnly = true`, render panel on every tab in `core_mod.list_tabs(session)`, emit error toast once.
   - `handle_unexpected_exit`: check `core.closing` / `core.is_read_only` / `has_live_tabs`; on startup failure (`not core.ready`), forget all tabs of `core`.
6. In `lua/ava-review/session/commands.lua`, `comments.lua`, `open.lua`, `open_local.lua`, `progress.lua`:
   - `comments.lua:expand_session_threads`: toggle `session.threads_expanded` (writes `core`), call `threads.redraw_all(session)`, and call `stream.refresh(tab_session, true)` for every tab in `core_mod.list_tabs(session)`.
   - `open.lua:find_existing_tab` and `open_local.lua:find_tab_for_worktree`: if the current tab already matches the target PR/worktree, return the current tab first.
   - `progress.lua`: separate `M.cancel_tab(session)` (cancels `session.active_progress` only) from `M.cancel_stream_progress(core)` (called on `shutdown_core`), keeping `M.cancel_all(session)` calling both for backwards compatibility.

- [ ] **Step 4: Run `multi_tab_sync_spec.lua` and all existing Lua specs**

Run:
```sh
XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/multi_tab_sync_spec.lua
./scripts/test-lua.sh
```
Expected: `multi_tab_sync_spec: ok` and all existing Lua specs pass.

- [ ] **Step 5: Commit Task 2**

```sh
git add lua/ava-review/session/ tests/lua/multi_tab_sync_spec.lua
git commit -m "feat(session): add shared ReviewCore and multi-tab state fan-out"
```

---

### Task 3: Cross-Tab Buffer Extmark Safety, Single `BufWritePost`, and Per-Tab Fresh Agent Isolation

help-me-pick: implement L2 (hours=1.5 cause=known material=familiar stakes=high verified=yes)

**Files:**
- Modify: `lua/ava-review/views/diff/init.lua:193-223,291-368`
- Modify: `lua/ava-review/agent/init.lua:31-183`
- Modify: `lua/ava-review/agent/terminal.lua:116-148,255-327`
- Modify: `lua/ava-review/agent/window.lua:92-134`
- Modify: `lua/ava-review/session/commands.lua:124-136`
- Create: `tests/lua/multi_tab_buffers_and_agent_spec.lua`

**Interfaces:**
- Consumes: `core_mod.list_tabs`, `core.primary_agent_tab`, `core.buf_write_group`, `session.is_cloned`, and protocol v14 `prepareAgentLaunch.fresh` from Tasks 1-2.
- Produces:
  - `diff.detach_core_write_hook(core)` (invoked by `shutdown_core` in `session/init.lua`).
  - `agent.ensure_open(session, on_ready, opts_or_kind)` accepting `opts = { agent_kind?, focus?, initial_prompt?, fresh?, direction?, width?, height? }` and setting `fresh = true` automatically for cloned/secondary tabs while claiming `core.primary_agent_tab` on first primary launch.
  - `agent_window.open_for_direction(session, buf, direction, kind, config, size_opts)` honoring optional `size_opts = { width?, height? }`.

- [ ] **Step 1: Write failing Lua spec `tests/lua/multi_tab_buffers_and_agent_spec.lua`**

Cover these assertions:
1. **Shared buffer extmarks on switch/close (unified & split):** Open `README.md` in BOTH Tab 1 and Tab 2 (unified mode). Switch Tab 1 to another buffer (`:enew`) and close Tab 1 -> `ava-review-diff` and `ava-review-threads` extmarks on `README.md` remain intact for Tab 2, and `gt` still finds the thread on line 2. Repeat in `split` mode -> Tab 1 and Tab 2 each get independent `ava-review://base/...` split windows; closing Tab 1 leaves Tab 2's split diff and RIGHT-side thread marks intact.
2. **Single `BufWritePost` across tabs:** With Tab 1 and Tab 2 both displaying `README.md` with a shifted local anchor extmark, save `README.md` (`:write`) -> engine log contains **exactly 1** `updateLocalAnchors` request, and both Tab 1 and Tab 2 refresh cleanly. Close Tab 1, edit and save `README.md` in Tab 2 -> `BufWritePost` STILL fires on `core.buf_write_group` (Review Focus #1).
3. **Per-tab fresh agent isolation (Review Focus #5):**
   - Scenario A (cloned tab opens agent first): Create Tab 2 (`is_cloned = true`) before Tab 1 opens an agent. Open agent in Tab 2 (`ga`) -> engine receives `prepareAgentLaunch` with `fresh = true`, spawns Tab 2's terminal with distinct UUID. Then open agent in Tab 1 (`ga`) -> engine receives `prepareAgentLaunch` with `fresh` absent/false, spawns Tab 1's terminal with primary UUID (`~= Tab 2 UUID`).
   - Scenario B (independent hide/show/close): Hiding Tab 2's agent (`ga`) leaves Tab 1's agent open; closing Tab 2 stops Tab 2's job while Tab 1's job stays live; restarting an exited agent in a cloned tab sends `fresh = true` again.
   - Scenario C (custom direction/size): Calling `agent.ensure_open(tab2, nil, { fresh = true, direction = "horizontal", height = 12 })` opens a horizontal split of height 12.

- [ ] **Step 2: Run spec to verify it fails**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/multi_tab_buffers_and_agent_spec.lua`
Expected: FAIL because `diff.clear` wipes shared buffer extmarks, `BufWritePost` fires twice, and `agent.ensure_open` does not pass `fresh = true`.

- [ ] **Step 3: Implement shared buffer diff safety and per-tab fresh agent isolation**

1. In `lua/ava-review/views/diff/init.lua`:
   - Update `is_buffer_drawn(session, buf)` to iterate `core_mod.list_tabs(session)` (checking `tab_session.diff and tab_session.diff.applied`).
   - Add `attach_core_write_hook(core)` creating `ava-review-diff-write-<core.id>` once on `core.buf_write_group` (falling back to the tab's `session.diff.group` when `session.core == nil` for plain-table tests). Inside `handle_buf_write_for_core(core, buf)`: resolve a live tab via `core_mod.find_preferred_tab(core)`, send `updateLocalAnchors` once, then clear/reapply all unified windows showing `buf` across `core_mod.list_tabs(core)` (collecting all `{ tab_session, win }` pairs, clearing `applied[win]` on all of them first, then calling `M.apply(tab_session, win)` on each valid window) and call `stream.refresh(tab_session, true)` across all sibling tabs.
   - Export `M.detach_core_write_hook(core)` and call it from `shutdown_core(core)` in `lua/ava-review/session/init.lua`.
2. In `lua/ava-review/agent/init.lua`:
   - Extend `normalize_open_opts` to preserve `fresh`, `direction`, `width`, and `height`.
   - Add `should_request_fresh_session(session, opts)`: returns `true` when `opts.fresh == true`, `session.is_cloned == true`, or (`session.core ~= nil` and `session.core.primary_agent_tab ~= nil` and `session.core.primary_agent_tab ~= session.tab`). When `false` and `session.core ~= nil`, set `session.core.primary_agent_tab = session.tab`.
   - Build `prepareAgentLaunch` params `{ agent = selected_agent, fresh = should_fresh or nil }` (omit `fresh` when false to keep existing primary request logs identical).
   - Forward `direction`, `width`, `height` through `spawn_agent_terminal` -> `terminal.spawn` -> `agent_window.open_for_direction`.
   - On `prepareAgentLaunch` error or spawn failure, call `require("ava-review.views.layout").clear_pending_clone_widths(session)` if present (used by Task 4).
3. In `lua/ava-review/agent/terminal.lua` and `lua/ava-review/agent/window.lua`:
   - In `terminal.find_agent_window(agent_state, target_tab)`: prefer windows in `target_tab` (when provided) before falling back to other tabs.
   - In `terminal.spawn` and `terminal.show`: read `direction = options.direction or config.agent_direction or "vertical"`, pass `{ width = options.width, height = options.height }` to `agent_window.open_for_direction`.
   - In `agent_window.open_split_window`: honor `size_opts.width` for vertical splits and `size_opts.height` for horizontal splits when provided.
4. In `lua/ava-review/session/commands.lua:find_agent_session`: check if any tab's `agent.buf == current_buf` BEFORE falling back to `session_mod.current()` when inside a terminal buffer, so `ga` inside a broken-out agent terminal always targets its owning tab.

- [ ] **Step 4: Run `multi_tab_buffers_and_agent_spec.lua` and full Lua test suite**

Run:
```sh
XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/multi_tab_buffers_and_agent_spec.lua
./scripts/test-lua.sh
```
Expected: All tests pass.

- [ ] **Step 5: Commit Task 3**

```sh
git add lua/ava-review/views/diff/init.lua lua/ava-review/agent/ lua/ava-review/session/init.lua lua/ava-review/session/commands.lua tests/lua/multi_tab_buffers_and_agent_spec.lua
git commit -m "feat(multi-tab): share buffer diff marks and isolate per-tab agent sessions"
```

---

### Task 4: `:tabnew` Interception, Layout Cloning, and Tab-Local Width Preservation

help-me-pick: implement L2 (hours=2.0 cause=known material=familiar stakes=high verified=yes)

**Files:**
- Create: `lua/ava-review/session/clone.lua`
- Modify: `lua/ava-review/session/init.lua`
- Modify: `lua/ava-review/session/open.lua:301`
- Modify: `lua/ava-review/session/open_local.lua:131`
- Modify: `lua/ava-review/agent/init.lua:165-183`
- Modify: `lua/ava-review/agent/window.lua:78-90`
- Modify: `lua/ava-review/views/layout.lua:164-226`
- Modify: `lua/ava-review/views/panel/init.lua:100-150`
- Modify: `lua/ava-review/views/stream/init.lua:78-91,123-149,216-304`
- Modify: `lua/ava-review/views/conversation/init.lua:136-165`
- Create: `tests/lua/multi_tab_clone_spec.lua`

**Interfaces:**
- Consumes: `core_mod`, `session.attach_tab_session`, `agent.ensure_open(..., { fresh = true, direction, width, height })` from Tasks 2-3.
- Produces (`lua/ava-review/session/clone.lua`):
  - `M.with_internal_tabnew(fn)`: runs `fn()` with re-entrancy-safe `internal_tabnew_depth` increment so internal Jpr `:tabnew` calls bypass cloning.
  - `M.attach(session_mod, augroup)`: registers `TabLeave`, `TabNew`, `TabEnter`, `TabNewEntered` handlers on `augroup`.
  - `M.capture_tab_snapshot(source_session) -> table`: pure-read snapshot of sidebar (open, width, cursor, view, `panel_hide_viewed`), visible in-tab agent (open, kind, direction, width, height, buf), filtered recursive `winlayout` editor tree (files, deleted readonly, stream, conversation, cursors/views, split dimensions), and `focus_role`.
  - `M.open_in_new_tab(source_session, override_target) -> TabSession|nil`: opens a new tab inside `with_internal_tabnew` and clones `source_session` with `override_target = { kind = "file" | "summary" | "conversation", path? }` (consumed by Task 5's `<C-t>`).
- Produces (`lua/ava-review/views/layout.lua`):
  - `M.clear_pending_clone_widths(session)`: clears `session.pending_clone_widths` when clone settlement finishes, agent spawn fails, or user explicitly toggles panel/agent.
- Produces (`lua/ava-review/views/conversation/init.lua`, `lua/ava-review/views/stream/init.lua`, `lua/ava-review/views/panel/init.lua`):
  - `panel.open(session, opts)` accepting optional `{ width?, focus? }` (clearing `pending_clone_widths` on `panel.toggle`).
  - `stream.show(session, opts)` / `stream.draw(session, stream, opts)` accepting optional `{ win? }` and caching `core.last_stream = { key = key, data = stream }`.
  - `conversation.show(session, opts)` accepting optional `{ target?, win?, initial_threads?, restore_view? }`, only calling `stream_view.close_left_window(session)` when `target_win` currently shows `session.stream.buffers.main`.

- [ ] **Step 1: Write failing Lua spec `tests/lua/multi_tab_clone_spec.lua`**

Cover these assertions:
1. **Bare `:tabnew` from editor file (unified & split diff):** Tab 1 shows `README.md` at line 2 with sidebar resized to 56 cols and `u` filter enabled. Run `:tabnew` -> Tab 2 opens in the same worktree `getcwd()`, has its own sidebar (width 56, `u` filter enabled), shows `README.md` at line 2 with diff applied, and focuses the editor. Resize Tab 2 sidebar to 32 cols -> Tab 1 stays 56 cols.
2. **`:tabnew` from diff sidebar panel:** Focus Tab 1's sidebar at `README.md`, run `:tabnew` -> Tab 2 duplicates sidebar + editor and focuses Tab 2's sidebar at `README.md`.
3. **`:tabnew` from full diff stream and from Diff summary / Conversation:** Duplicates stream (including split left half when in split mode) and conversation view into Tab 2 with distinct `ava-review://stream/...` and `ava-review://conversation/...` buffers.
4. **`:tabnew` with multiple editor splits:** Tab 1 has `README.md` and `src/main.lua` side-by-side in the main editor -> `:tabnew` duplicates both splits in Tab 2 with both diffs applied.
5. **`:tabnew` with open agent panel vs hidden background agent (Review Focus #4):**
   - When Tab 1 has an open vertical agent panel (width 62) and cursor is inside the agent panel, `:tabnew` duplicates sidebar + editor + spawns a **fresh** agent panel (`prepareAgentLaunch` receives `fresh = true`, distinct terminal buffer/session, width 62, focused).
   - When Tab 1's agent is **hidden** (running job, window closed via `ga`), `:tabnew` does **NOT** open an agent window in Tab 2!
6. **`:tabnew` from transient floating modal (Review Focus #4):** Open thread popup or cheatsheet in Tab 1 and run `:tabnew` -> modal is not cloned, Tab 2 focuses editor (or sidebar if editor closed).
7. **`:tabnew` with closed editor (sidebar + open agent only):** Tab 2 opens with sidebar + fresh agent and no stray empty editor window.
8. **`:tabnew <file>` and `:tab split`:** `:tabnew src/main.lua` wraps `src/main.lua` in Tab 2's cloned review chrome; `:tab split` while focused on the sidebar panel clones the review layout cleanly instead of placing raw `ava-review://panel/...` in the editor.
9. **`<C-w>T` breakout guard:** Breaking out Tab 1's agent terminal window with `vim.cmd("wincmd T")` moves the agent buffer to a new tab WITHOUT cloning a second review session.
10. **Internal `:tabnew` bypass:** Calling `:AvaReview open` / `:AvaReview local` or opening `agent_direction = "tab"` from inside Tab 1 does not trigger review cloning.

- [ ] **Step 2: Run spec to verify it fails**

Run: `XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/multi_tab_clone_spec.lua`
Expected: FAIL because `ava-review.session.clone` does not exist and `:tabnew` creates a plain non-Ava Review tab.

- [ ] **Step 3: Implement `lua/ava-review/session/clone.lua` and view/layout hooks**

1. Create `lua/ava-review/session/clone.lua`:
   - `with_internal_tabnew(fn)` using `internal_tabnew_depth` with `pcall` + `finally` decrement.
   - `capture_tab_snapshot(source_session)`: inspect panel, in-tab visible agent (`win_get_tabpage == source_tab`, direction, width/height), recursive `winlayout` filtered by `not main_window.is_side` and non-floating, focus role with transient-float fallback, cached conversation threads if visible.
   - `TabLeave` / `TabNew` / `TabEnter` / `TabNewEntered` handlers with `<C-w>T` moved-window check and buffer classification (bare `:tabnew` vs `:tab split` on Jpr UI buffer vs explicit `:tabnew <file>`).
   - `clone_into_tab(new_tab, snapshot, override_target)` and `open_in_new_tab(source_session, override_target)` following the 8-step sequence in Spec §5.
2. Wrap internal `vim.cmd("tabnew")` calls with `require("ava-review.session.clone").with_internal_tabnew(...)` in `lua/ava-review/session/init.lua`, `lua/ava-review/session/open.lua`, `lua/ava-review/session/open_local.lua`, and `lua/ava-review/agent/window.lua`.
3. Wire `clone.attach(M, augroup)` inside `setup_session_autocmds()` in `lua/ava-review/session/init.lua`.
4. Update `lua/ava-review/views/layout.lua`:
   - In `reconcile(session, opts)`: if `session.pending_clone_widths` is set, read `panel_width = pending.panel or config.panel_width` and `agent_width = pending.agent or agent_window.get_vertical_width(...)`. Once reconciled, clear `session.pending_clone_widths` if `not pending.awaiting_agent` or `info.agent_win ~= nil`.
   - Export `M.clear_pending_clone_widths(session)`; call it from `panel.toggle` and `agent.toggle` (so explicit toggles return to configured widths, keeping `layout_and_panel_toggle_spec.lua` green).
5. Update `lua/ava-review/views/panel/init.lua`:
   - `M.open(session, opts)`: accept optional `{ width?, focus? }` (default `focus = true`), applying `opts.width` when provided and restoring previous window when `opts.focus == false`.
6. Update `lua/ava-review/views/stream/init.lua`:
   - Support optional `opts.win` in `M.show`, `M.draw`, `M.place` (using `opts.win` when valid instead of `find_stream_window`), and store `session.last_stream = { key = state.key, data = stream }` (writes to `core.last_stream`) inside `M.draw`.
7. Update `lua/ava-review/views/conversation/init.lua`:
   - Support optional `opts.win`, `opts.initial_threads`, and `opts.restore_view` in `M.show(session, opts)`.
   - Only call `stream_view.close_left_window(session)` when `vim.api.nvim_win_get_buf(target_win)` is `session.stream.buffers.main`.

- [ ] **Step 4: Run `multi_tab_clone_spec.lua` and full Lua test suite**

Run:
```sh
XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/multi_tab_clone_spec.lua
./scripts/test-lua.sh
```
Expected: `multi_tab_clone_spec: ok` and all existing Lua specs (including `layout_and_panel_toggle_spec.lua`) pass.

- [ ] **Step 5: Commit Task 4**

```sh
git add lua/ava-review/session/ lua/ava-review/agent/window.lua lua/ava-review/views/ tests/lua/multi_tab_clone_spec.lua
git commit -m "feat(session): duplicate Jpr review layout and fresh agent on tabnew"
```

---

### Task 5: Diff Sidebar Open-Target Shortcuts (`<C-t>`, `<C-v>`, `<C-x>`), Cheatsheet, and Docs

help-me-pick: implement L1 (hours=1.5 cause=known material=familiar stakes=moderate verified=yes)

**Files:**
- Modify: `lua/ava-review/init.lua:50-66`
- Modify: `lua/ava-review/views/main_window.lua`
- Modify: `lua/ava-review/views/layout.lua:195-215`
- Modify: `lua/ava-review/views/panel/init.lua:233-249`
- Modify: `lua/ava-review/views/panel/keymaps.lua:152-177`
- Modify: `lua/ava-review/views/panel/navigation.lua:159-192`
- Modify: `lua/ava-review/session/commands.lua:164-192`
- Modify: `lua/ava-review/views/cheatsheet.lua:106-122`
- Modify: `tests/lua/cheatsheet_spec.lua`
- Create: `tests/lua/panel_open_targets_spec.lua`
- Modify: `docs/protocol.md`, `docs/architecture.md`, `docs/decisions.md`, `README.md`

**Interfaces:**
- Consumes: `clone.open_in_new_tab(session, override_target)` and `conversation.show(session, { target, win })` from Task 4.
- Produces:
  - Config keys in `ava-review.defaults.keys`: `panel_open_tab = "<C-t>"`, `panel_open_vsplit = "<C-v>"`, `panel_open_split = "<C-x>"`.
  - `main_window.validate_worktree_path(session, path) -> string|nil, string|nil`
  - `main_window.open_split(session, direction) -> integer` (`direction`: `"vertical"` | `"horizontal"`, always `"right"` / `"below"` relative to `find_existing(session)` or `find(session)` when closed).
  - `panel.open_under_cursor(session, target_mode)` (`"current" | "tab" | "vsplit" | "split"`).

- [ ] **Step 1: Write failing Lua specs `tests/lua/panel_open_targets_spec.lua` and update `tests/lua/cheatsheet_spec.lua`**

In `tests/lua/panel_open_targets_spec.lua`, cover:
1. `<C-t>` on a file row opens a new review tab showing that file (focused, diff applied) while preserving the source tab's file, sidebar width, and `u` filter; when the source tab has an open agent panel, `<C-t>` also opens a fresh agent session (`fresh = true`) in the new tab.
2. `<C-t>` on Diff summary and PR conversation rows opens a new review tab showing summary/conversation.
3. `<C-v>` opens the selected file in a vertical split to the right of the active editor window; `<C-x>` opens it in a horizontal split below the active editor window; both apply diffs and keep the sidebar/agent widths intact.
4. **Split-diff adjacency with `splitright = false` & `splitbelow = false` (Review Focus #2):** In `split` diff mode with `vim.o.splitright = false` and `vim.o.splitbelow = false`, `<C-v>` on `src/main.lua` keeps `[Base README | README.md]` paired to the left of `[Base main | src/main.lua]` (never wedged between Base README and README.md).
5. `<C-v>` / `<C-x>` on Diff summary and PR conversation open conversation in a vertical/horizontal split alongside an existing file or split diff stream without closing the stream's `left_win`.
6. **Closed editor fallback:** With only sidebar open (editor closed), `<C-v>` and `<C-x>` open the file in a newly created main editor window beside the sidebar.
7. **Directory, filter pill, and unsafe path no-ops (Review Focus #3):** `<C-t>`, `<C-v>`, `<C-x>` on a directory row or filter pill do nothing; on a worktree-escaping path (`../outside.txt`), they report an error and create zero new tabs or split windows.
8. **`last_editor_win` & `gv` in multi-split editor:** With File A and File B in splits, entering File B then jumping to sidebar makes `<CR>` replace File B and `<C-v>` split File B; pressing `gv` inside File B advances File B without changing File A.
9. **Custom and disabled `config.keys`:** Overriding `panel_open_tab = "T"` and `panel_open_split = false` binds `T`, skips `<C-x>`, and reflects both in `:AvaReview keys` (`cheatsheet_spec.lua`).

- [ ] **Step 2: Run specs to verify they fail**

Run:
```sh
XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/panel_open_targets_spec.lua
XDG_STATE_HOME=$(mktemp -d) nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua
```
Expected: FAIL because the new keymaps and helpers do not exist yet.

- [ ] **Step 3: Implement sidebar open-target shortcuts, `main_window` split tracking, cheatsheet, and docs**

1. In `lua/ava-review/init.lua`: add `panel_open_tab = "<C-t>"`, `panel_open_vsplit = "<C-v>"`, `panel_open_split = "<C-x>"` to `M.defaults.keys`.
2. In `lua/ava-review/views/main_window.lua`:
   - Add `M.track_last_editor_window(session, win)` (called from `layout.lua`'s tab autocmd on `WinEnter` when `not M.is_side(session, win)` and `vim.api.nvim_win_get_tabpage(win) == session.tab`).
   - Update `M.find_existing(session)` to return `session.last_editor_win` first when valid, in `session.tab`, and not a side/floating window.
   - Extract `M.validate_worktree_path(session, path)` returning `full_path` or `nil, error_message` and reuse it inside `M.edit`.
   - Add `M.open_split(session, direction)`: if `M.find_existing(session)` is nil, return `M.find(session)`; else open a `bufhidden = "wipe"` scratch buffer via `vim.api.nvim_open_win(placeholder, true, { split = direction == "vertical" and "right" or "below", win = anchor_win })`, set `session.last_editor_win = win`, and return `win`.
3. In `lua/ava-review/views/panel/init.lua` and `lua/ava-review/views/panel/keymaps.lua`:
   - Add `M.open_under_cursor(session, target_mode)` (`"current" | "tab" | "vsplit" | "split"`), keeping `M.open_file_under_cursor(session)` delegating to `M.open_under_cursor(session, "current")`.
   - Validate file paths with `main_window.validate_worktree_path` before calling `main_window.open_split` or `clone.open_in_new_tab`.
   - In `panel/keymaps.lua`, bind configured `keys.panel_open_tab`, `keys.panel_open_vsplit`, and `keys.panel_open_split` when non-empty strings.
4. In `lua/ava-review/views/panel/navigation.lua` and `lua/ava-review/session/commands.lua`:
   - Pass `target_win = vim.api.nvim_get_current_win()` from `toggle_viewed_in_session` (`gv` on a file buffer) into `advance_after_viewed(session, updated_view, { path }, { focus_next = true, target_win = origin_win })` and prefer `opts.target_win` when valid and in `session.tab`.
5. In `lua/ava-review/views/cheatsheet.lua`:
   - Add `panel_open_tab`, `panel_open_vsplit`, and `panel_open_split` entries via `create_key_entry_from_binding` under `"PR Sidebar Panel"`.
6. Update documentation in the same change:
   - `docs/protocol.md`: version 14 header, `initialize` table, and `prepareAgentLaunch` `{ "agent"?, "fresh"? }` description.
   - `docs/architecture.md`: protocol 14, `ava-review.session.core`, `ava-review.session.clone`, multi-tab session lifecycle, shared buffer marks, per-tab fresh agent sessions, `main_window` split tracking, and new sidebar shortcuts.
   - `docs/decisions.md`: add architectural decision record for multi-tab review sessions (`ReviewCore` + `TabSession`, `PROTOCOL_VERSION = 14`, `prepareAgentLaunch.fresh`, and sidebar open-target shortcuts).
   - `README.md`: document `:tabnew` review duplication and `<C-t>` / `<C-v>` / `<C-x>` sidebar shortcuts plus `keys.panel_open_*` options.

- [ ] **Step 4: Run full workspace verification (`just check`) and rebuild bundled binary**

Run:
```sh
just check
cargo build --release -p ava-review
```
Expected: Formatting, clippy (`-D warnings`), all Rust tests, and all Lua specs pass; bundled release binary rebuilt for protocol v14.

- [ ] **Step 5: Commit Task 5**

```sh
git add lua/ tests/ docs/protocol.md docs/architecture.md docs/decisions.md README.md
git commit -m "feat(panel): add tab and split open shortcuts and update docs"
```

---

## Final Review

help-me-pick: bug-hunting-and-code-review L3 (hours=0.5 cause=unknown material=familiar stakes=moderate verified=yes)

- Run full branch verification (`just check`) across all commits from `main`.
- Execute `/avandar-code-review` across the full branch diff, fix every violation, re-run `just check`, and commit review fixes.
- Execute full `/diff-review` (Initial mode), copy the generated walkthrough to `docs/code-walkthroughs/2026-12-03_multi-tab-review-and-panel-splits.md`, commit, and verify `just check` is green.
