# Standalone Coding Agent Panel and Visual Code-Range Insertion Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Allow `<leader>A` and `:AvaReview agent [claude|codex]` to open and toggle a per-tab standalone coding-agent panel outside any active review, and build native Visual-mode `<leader>A` code-range reference insertion (`[basename:L1-L2](/abs/path:L1-L2)` pasted without Enter) for both standalone and review tabs.

**Architecture:** Introduce a lightweight per-tab standalone agent host (`lua/ava-review/agent/standalone.lua`) outside `ava-review.session.by_tab` so review sessions stay strictly isolated while reusing `ava-review.agent/{init,command,terminal,window,delivery}` and `ava-review.views.layout`. Add `lua/ava-review/agent/reference.lua` for pure visual/range Markdown link building and a non-submitting `enqueue_pty_insert` path in `lua/ava-review/agent/delivery.lua` that shares readiness gating, FIFO serialization, and Claude Vim-mode `VISUAL` handling with zero polling.

**Tech Stack:** Neovim 0.11+ Lua API, built-in `:terminal` / `vim.fn.jobstart`, headless Neovim test suite (`./scripts/test-lua.sh`), `just check`.

**Spec:** `docs/superpowers/specs/2026-12-10-standalone-agent-panel-design.md`

## Global Constraints

- Lua-only change inside `ava-review.nvim`; no Rust crate edits and no `PROTOCOL_VERSION` bump (stays `16`).
- Four-tier Neovim shortcut convention (`AGENTS.md`, `tests/lua/shortcut_conventions_spec.lua`): `<leader>A` (`toggle_agent`) is an approved Tier 2 leader key; never bind `ga` by default; maintain `<Plug>(ava-review-toggle-agent)` parity and clean remap/disable/reload behavior without deleting unrelated user mappings.
- Interactive Command Palette & Schema-to-TUI Invariant (`AGENTS.md`): `:AvaReview agent [claude|codex]` stays in `lua/ava-review/commands/schema/` with human-readable label, concise helper text (no em dashes), smart defaults, and non-interactive parity.
- Standalone hosts must never be stored in `ava-review.session.by_tab` or returned by `session.current()`, and must never inherit `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, or `AVA_REVIEW_COMPARISON`.
- Visual code-range insertion must bracketed-paste without submitting (no `\r`, `\t`, or `\24`).
- Code style (`AGENTS.md`): functions `<= 45` lines, descriptive names, docstrings on exported functions, no em dashes (`U+2014`), update `docs/` and `README.md` in the same branch.

## Review Focus

- **Visual `<leader>A` on unnamed, scratch, or panel buffers:** Must exit Visual mode, warn `"no file reference for this selection"`, and neither toggle/hide an open agent panel nor spawn a new one (pinned in Task 2).
- **Pre-existing user `<leader>A` mapping or `setup({ keys = { toggle_agent = false } })` before `plugin/ava-review.lua` reloads:** Must never delete unrelated user `<leader>A` mappings and must never re-bind default `<leader>A` after `setup()` disabled or remapped it (pinned in Task 3).
- **Standalone `:tcd` change after agent exit and ambient `AVA_REVIEW_*` env vars:** Respawning a standalone agent after exit must use the tab's current `vim.fn.getcwd()`, and standalone jobs must strip `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, and `AVA_REVIEW_COMPARISON` even when set in Neovim's environment (pinned in Task 2).
- **Visual `<leader>A` triggered before `\27[?2004h` readiness or mid-flight during a `gS` dispatch:** Must wait for readiness and serialize behind in-flight dispatches in FIFO order, writing only sanitized bracketed paste bytes with no submit bytes (pinned in Task 1).
- **Standalone breakout tab (`agent_direction = "tab"` / `:tab split`) and `:tabclose` cleanup:** Pressing `<leader>A` inside a standalone breakout tab must hide the breakout tab and return focus to the originating tab while keeping the agent alive; closing the originating tab with a hidden standalone agent must stop the background job and wipe its buffer (pinned in Task 2).

---

## File Structure

- Create `lua/ava-review/agent/reference.lua`: Pure visual/range selection-to-Markdown-link formatting (`build_reference_link`, `build_insertion_text`, `build_stream_references`, `build_from_selection`) plus thin editor capture helpers (`capture_visual_selection`, `capture_range_selection`).
- Create `lua/ava-review/agent/standalone.lua`: Per-tab standalone host registry (`by_tab`, `find_for_current`, `get_or_create_for_tab`, `close_tab`, `close_all`, `create_clean_env`) with `TabClosed`/`VimLeavePre` cleanup and `views.layout.attach`.
- Modify `lua/ava-review/agent/delivery.lua`: Add `enqueue_pty_insert(session, agent_state, text, on_inserted)` reusing readiness, FIFO serialization, and Claude Vim-mode `VISUAL` `<Esc>` handling without sending submit bytes.
- Modify `lua/ava-review/agent/init.lua`: Add `find_target_for_current(should_create)` and `toggle_or_insert(agent_kind, selection)`; add direct standalone spawn branch in `ensure_open` skipping `prepareAgentLaunch` RPC and review env vars.
- Modify `lua/ava-review/agent/terminal.lua`: Accept optional `clear_env` in `spawn` options and skip binding `toggle_panel` (`gP`) on standalone agent buffers.
- Modify `plugin/ava-review.lua`, `lua/ava-review/keymaps.lua`, `lua/ava-review/init.lua`: Define `<Plug>(ava-review-toggle-agent)` in `{ "n", "x" }`, bind global `n`/`x` `<leader>A` with reload/override safety, and bind review buffer `toggle_agent` in `{ "n", "x" }`.
- Modify `lua/ava-review/commands/dispatch.lua`, `lua/ava-review/session/commands.lua`: Forward Visual selection / Ex range from `<Plug>(ava-review-toggle-agent)` and `:[range]AvaReview agent` into `agent.toggle_or_insert`.
- Modify `lua/ava-review/commands/schema/init.lua`, `lua/ava-review/commands/schema/predicates.lua`, `lua/ava-review/tui/context.lua`: Enable `:AvaReview agent` outside review sessions and report live standalone agent state in TUI context.
- Modify `lua/ava-review/views/cheatsheet.lua`, `docs/architecture.md`, `docs/decisions.md`, `README.md`: Document standalone agent panels and Visual `<leader>A` range insertion.
- Create tests: `tests/lua/agent_reference_spec.lua`, `tests/lua/agent_standalone_spec.lua`.
- Update tests: `tests/lua/agent_delivery_spec.lua`, `tests/lua/agent_terminal_spec.lua`, `tests/lua/command_spec/surface.lua`, `tests/lua/command_spec/dispatch.lua`, `tests/lua/session_shortcuts_spec.lua`, `tests/lua/shortcut_conventions_spec.lua`, `tests/lua/palette_and_open_picker_spec/{palette,filtering,session_integration}.lua`, `tests/lua/cheatsheet_spec.lua`.

---

### Task 1: Visual Selection Reference Builder and Non-Submitting PTY Insert

**Files:**
- Create: `lua/ava-review/agent/reference.lua`
- Modify: `lua/ava-review/agent/delivery.lua`
- Create: `tests/lua/agent_reference_spec.lua`
- Modify: `tests/lua/agent_delivery_spec.lua`

**Interfaces:**
- Consumes: `ava-review.agent.delivery.build_bracketed_paste_from_prompt(prompt)` and existing `delivery.lua` readiness/queue machinery.
- Produces:
  - `ava-review.agent.reference`:
    - `build_reference_link(absolute_path, first_line, last_line) -> string|nil`
    - `build_insertion_text(reference, should_append) -> string`
    - `build_stream_references(worktree, targets, line1, line2) -> string|nil`
    - `build_from_selection(target, selection) -> string|nil`
    - `capture_visual_selection() -> table|nil` (returns `{ buf, line1, line2, bufname, buftype, base_path }` and exits Visual mode)
    - `capture_range_selection(line1, line2) -> table|nil`
  - `ava-review.agent.delivery`:
    - `enqueue_pty_insert(session, agent_state, text, on_inserted)`

- [ ] **Step 1: Write failing tests in `tests/lua/agent_reference_spec.lua` and `tests/lua/agent_delivery_spec.lua`**

In `tests/lua/agent_reference_spec.lua`, cover:
- `build_reference_link`: single line (`[a.lua:10](/tmp/a.lua:10)`), multi-line (`[a.lua:10-20](/tmp/a.lua:10-20)`), reversed range (`20, 10` -> `10-20`), label `[`/`]` escaping (`[foo\[1\].lua:3](/tmp/foo[1].lua:3)`), target space/tab/`(`/`)` percent-encoding (`[a (1).lua:2](/tmp/my%20dir/a%20%281%29.lua:2)`), invalid/empty inputs returning `nil`.
- `build_insertion_text`: `should_append = false` returns `ref`; `should_append = true` returns `" " .. ref`.
- `build_stream_references`: groups contiguous rows per file into one span, handles multi-file selection joined by `" "`, ignores non-line/header targets, returns `nil` when no targets match.
- `build_from_selection`: resolves real file (`buftype == ""`), review base diff (`selection.base_path` joined with `target.worktree`), review stream buffer (`target.stream.buffers.main` and `left`), and returns `nil` for unnamed, `nofile`, `terminal`, and non-stream `ava-review://` buffers.
- `capture_visual_selection` and `capture_range_selection`: returns `nil` in Normal mode; in Visual line mode (`Vjj`) captures sorted `{ line1, line2, buf, bufname, buftype, base_path }` and returns editor to Normal mode; `capture_range_selection(4, 2)` normalizes to `line1 = 2, line2 = 4`.

In `tests/lua/agent_delivery_spec.lua`, append tests for `delivery.enqueue_pty_insert`:
- Waits until `\27[?2004h` readiness (and works via fallback timer), then writes ONLY `\27[200~<sanitized>\27[201~` (1 write, zero `\r`/`\t`/`\24`), invokes `on_inserted`.
- Serializes FIFO behind an in-flight `enqueue_pty_dispatch` so the insert writes only after the earlier dispatch's submit chord finishes, and writes no submit bytes for the insert itself.
- In Claude Vim `-- VISUAL --` mode, sends `\27` before bracketed paste and still sends zero submit bytes after paste.
- Skips write and callback if `agent_state.exited` or `session.closing` is true.

- [ ] **Step 2: Run the new specs to confirm RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_reference_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_delivery_spec.lua
```
Expected: `agent_reference_spec.lua` fails with module `ava-review.agent.reference` not found; `agent_delivery_spec.lua` fails with `enqueue_pty_insert` nil.

- [ ] **Step 3: Implement `lua/ava-review/agent/reference.lua` and `enqueue_pty_insert` in `lua/ava-review/agent/delivery.lua`**

- Create `lua/ava-review/agent/reference.lua` implementing all six exported functions (each helper `<= 45` lines, docstrings on exports, no em dashes).
- In `lua/ava-review/agent/delivery.lua`, extend the queue entry shape with `submit = entry.submit ~= false`: when `submit == false`, `paste_and_submit` writes only `build_bracketed_paste_from_prompt(prompt)` and immediately calls `complete_submitted_dispatch` without scheduling submit delay/bytes. Add `M.enqueue_pty_insert(session, agent_state, text, on_inserted)` queuing `{ session = session, dispatch = { prompt = text }, submit = false, on_submitted = on_inserted }` and calling `drain_next_dispatch(agent_state)`.

- [ ] **Step 4: Run tests to verify GREEN**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_reference_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_delivery_spec.lua
```
Expected: `agent_reference_spec: ok` and `agent_delivery_spec: ok`.

- [ ] **Step 5: Commit Task 1**

```bash
git add lua/ava-review/agent/reference.lua lua/ava-review/agent/delivery.lua tests/lua/agent_reference_spec.lua tests/lua/agent_delivery_spec.lua
git commit -m "feat(agent): add visual reference link builder and non-submitting PTY insert"
```

---

### Task 2: Standalone Per-Tab Agent Host and Direct Launch

**Files:**
- Create: `lua/ava-review/agent/standalone.lua`
- Modify: `lua/ava-review/agent/init.lua`
- Modify: `lua/ava-review/agent/terminal.lua`
- Create: `tests/lua/agent_standalone_spec.lua`
- Modify: `tests/lua/agent_terminal_spec.lua`

**Interfaces:**
- Consumes: `ava-review.agent.reference`, `ava-review.agent.delivery.enqueue_pty_insert`, `ava-review.agent.command.create_launch_argv_from_plan`, `ava-review.views.layout.{attach,detach,reconcile}`.
- Produces:
  - `ava-review.agent.standalone`:
    - `by_tab`: table mapping tab handle -> standalone host `{ tab, worktree, is_standalone = true, agent }`
    - `create_clean_env(base_env) -> table` (copies env table without `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, `AVA_REVIEW_COMPARISON`)
    - `find_for_current() -> table|nil`
    - `get_or_create_for_tab(tab) -> table`
    - `close_tab(tab)`
    - `close_all()`
  - `ava-review.agent`:
    - `find_target_for_current(should_create) -> table|nil`
    - `toggle_or_insert(agent_kind, selection)`
    - `ensure_open(target, on_ready, options_or_kind)` (now supports `target.is_standalone == true` without RPC)

- [ ] **Step 1: Write failing tests in `tests/lua/agent_standalone_spec.lua` and `tests/lua/agent_terminal_spec.lua`**

In `tests/lua/agent_standalone_spec.lua`, cover:
- Standalone toggle outside any review: opens a vertical agent split in the tab's `getcwd()` using configured `claude_cmd`, `claude_model`, `claude_effort` (and `codex_cmd` when `agent_kind = "codex"`), WITHOUT `--session-id`/`--resume` and WITHOUT `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, `AVA_REVIEW_COMPARISON` (even when `vim.env.AVA_REVIEW_SOCKET` is set in Neovim!).
- `session.current()` remains `nil`, `session.by_tab` remains empty, and `ava_review.statusline()` remains `""` while standalone agent is open.
- Hide-without-quitting on second toggle (`is_open == false`, `has_live_agent == true`), reopen on third toggle reusing same job and buffer.
- Per-tab isolation: Tab 1 (`:tcd dir1`) and Tab 2 (`:tcd dir2`) launch separate standalone agents in their respective working directories; closing Tab 2 stops Tab 2's job and wipes its buffer without affecting Tab 1's agent.
- Respawn after agent exit after `:tcd dir3` starts the new process in `dir3`.
- Standalone breakout tab (`agent_direction = "tab"`): calling `toggle_or_insert()` from the breakout tab hides the breakout tab and returns focus to the originating tab while keeping the job alive; `:tabclose` on the originating tab stops the hidden background job and deletes its buffer.
- Visual selection insertion (`toggle_or_insert(nil, selection)`):
  - On a real file when no agent is live: spawns standalone agent, focuses it, and pastes `[basename:L1-L2](/abs/path:L1-L2)` with NO leading space and NO trailing Enter/Tab/Ctrl+X.
  - Second visual selection while agent is live: leaves panel open (does NOT hide it) and pastes `" " .. link` with leading space and NO trailing submit byte.
  - On an unnamed / `nofile` buffer: warns `"no file reference for this selection"` and neither hides an open agent nor spawns one when closed.
- Review session precedence: when an active review session exists in the current tab, `find_target_for_current(true)` returns the review session (never creating a standalone host) and visual selection on a review base diff or stream buffer inserts into the review agent.

In `tests/lua/agent_terminal_spec.lua`, add assertion:
- Spawning with `session.is_standalone = true` binds `toggle_agent` (`<leader>A`) on the terminal buffer and does NOT bind `toggle_panel` (`gP`).

- [ ] **Step 2: Run the new specs to confirm RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_standalone_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_terminal_spec.lua
```
Expected: `agent_standalone_spec.lua` fails with module `ava-review.agent.standalone` not found; `agent_terminal_spec.lua` fails on `gP` still bound on standalone terminal.

- [ ] **Step 3: Implement `lua/ava-review/agent/standalone.lua` and update `lua/ava-review/agent/init.lua` and `lua/ava-review/agent/terminal.lua`**

- Create `lua/ava-review/agent/standalone.lua` with:
  - `M.by_tab = {}`
  - `M.create_clean_env(base_env)` copying `base_env or vim.fn.environ()` with `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, `AVA_REVIEW_COMPARISON` set to `nil`.
  - Lazy augroup `ava-review-standalone-agent` registering `TabClosed` (iterating `M.by_tab`, closing any invalid tab) and `VimLeavePre` (`M.close_all()`).
  - `M.find_for_current()` checking current terminal buffer against all hosts in `M.by_tab` first (breakout tab support), then `M.by_tab[vim.api.nvim_get_current_tabpage()]`.
  - `M.get_or_create_for_tab(tab)` creating `{ tab = target_tab, worktree = vim.fn.getcwd(), is_standalone = true, agent = nil }`, storing in `M.by_tab[target_tab]`, attaching autocmds and `require("ava-review.views.layout").attach(host)`.
  - `M.close_tab(tab)` and `M.close_all()`.
- Update `lua/ava-review/agent/terminal.lua`:
  - Pass `clear_env = options.clear_env == true` to `jobstart` in `start_terminal_job` (only when `options.clear_env == true`).
  - Pass `session.is_standalone ~= true` into `bind_agent_buffer_keys` so `toggle_panel` (`gP`) is skipped on standalone buffers while `toggle_agent` is always bound.
- Update `lua/ava-review/agent/init.lua`:
  - Export `M.find_target_for_current(should_create)` checking review session (current terminal buffer match across `session.by_tab` or `session.current()`) before `standalone.find_for_current()` and optional `standalone.get_or_create_for_tab()`.
  - In `spawn_agent_terminal`: when `session.is_standalone == true`, pass `env = standalone.create_clean_env()` and `clear_env = true` to `terminal.spawn`.
  - In `M.ensure_open`: when `session.is_standalone == true` and no live agent exists, update `session.worktree = vim.fn.getcwd()`, clean up any exited buffer via `terminal.close(session, session.agent)`, spawn directly with `{ kind = selected_agent }`, and call `on_ready(agent_state)` if started (skipping `prepareAgentLaunch`).
  - Export `M.toggle_or_insert(agent_kind, selection)` handling Normal toggle vs Visual/range insertion using `ava-review.agent.reference` and `delivery.enqueue_pty_insert` (checking `has_live_agent` before `ensure_open` for `should_append`, warning `"no file reference for this selection"` when `reference.build_from_selection` returns `nil`, and using `focus = true`).

- [ ] **Step 4: Run tests to verify GREEN**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_standalone_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_terminal_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua
```
Expected: `agent_standalone_spec: ok`, `agent_terminal_spec: ok`, `agent_spec: ok`.

- [ ] **Step 5: Commit Task 2**

```bash
git add lua/ava-review/agent/standalone.lua lua/ava-review/agent/init.lua lua/ava-review/agent/terminal.lua tests/lua/agent_standalone_spec.lua tests/lua/agent_terminal_spec.lua
git commit -m "feat(agent): support per-tab standalone agent panel and visual reference insert"
```

---

### Task 3: Global `<leader>A` Keymaps, Visual `<Plug>`, and Command Dispatch

**Files:**
- Modify: `plugin/ava-review.lua`
- Modify: `lua/ava-review/keymaps.lua`
- Modify: `lua/ava-review/init.lua`
- Modify: `lua/ava-review/commands/dispatch.lua`
- Modify: `lua/ava-review/session/commands.lua`
- Modify: `tests/lua/command_spec/surface.lua`
- Modify: `tests/lua/command_spec/dispatch.lua`
- Modify: `tests/lua/session_shortcuts_spec.lua`
- Modify: `tests/lua/shortcut_conventions_spec.lua`

**Interfaces:**
- Consumes: `ava-review.agent.toggle_or_insert(agent_kind, selection)`, `ava-review.agent.reference.{capture_visual_selection,capture_range_selection}`.
- Produces:
  - Global Normal + Visual `<leader>A` -> `<Plug>(ava-review-toggle-agent)` (configurable/disableable via `setup({ keys = { toggle_agent = ... } })`).
  - `session.agent_current(agent_kind, selection)` delegating to `agent.toggle_or_insert(agent_kind, selection)`.
  - `dispatch.action("toggle_agent")` capturing visual selection when in Visual mode; `:[range]AvaReview agent [claude|codex]` forwarding range selection when `command_options.range > 0`.

- [ ] **Step 1: Write failing tests in `command_spec/surface.lua`, `command_spec/dispatch.lua`, `session_shortcuts_spec.lua`, and `shortcut_conventions_spec.lua`**

- `tests/lua/command_spec/surface.lua`:
  - Assert `<Plug>(ava-review-toggle-agent)` exists in both `"n"` and `"x"` modes.
  - Assert default global `<leader>A` maps to `<Plug>(ava-review-toggle-agent)` in both `"n"` and `"x"`.
  - Assert `setup({ keys = { toggle_agent = false } })` removes both `"n"` and `"x"` plugin-owned `<leader>A` while leaving `<Plug>(ava-review-toggle-agent)` defined; preserves an unrelated user `<leader>A` map when disabling/remapping; remapping to `"gA"` binds `"gA"` in `"n"` and `"x"` and removes old plugin `<leader>A`; reloading `plugin/ava-review.lua` after `setup({ keys = { toggle_agent = false | "gA" } })` never re-binds `<leader>A`.
  - Assert `bind_buffer_keys` binds `<leader>A` in both `"n"` and `"x"`.
- `tests/lua/command_spec/dispatch.lua`:
  - Assert Normal `<leader>A` calls `session.agent_current(nil, nil)` and stays in Normal mode.
  - Assert Visual `Vjj<leader>A` and reverse Visual `Vkk<leader>A` call `session.agent_current(nil, selection)` with sorted `line1`/`line2`, exit Visual mode to Normal mode, and work even on a plain non-review buffer without `bind_buffer_keys`.
  - Assert `1,3AvaReview agent` and `1,3AvaReview agent codex` forward range `selection` (`line1 = 1, line2 = 3`) to `session.agent_current`.
- `tests/lua/session_shortcuts_spec.lua`:
  - Assert review buffers bind `<leader>A` in `"x"` mode too (and respect `keys.toggle_agent = false` in both `"n"` and `"x"`).
- `tests/lua/shortcut_conventions_spec.lua`:
  - Assert `plugin/ava-review.lua` binds default `toggle_agent` (`<leader>A`) to `<Plug>(ava-review-toggle-agent)` in both `"n"` and `"x"`, and `<Plug>(ava-review-toggle-agent)` exists in `"x"` mode.

- [ ] **Step 2: Run the updated specs to confirm RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/session_shortcuts_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
```
Expected: FAIL on missing Visual `<Plug>(ava-review-toggle-agent)`, missing global `<leader>A`, and missing visual selection forwarding.

- [ ] **Step 3: Implement global `<leader>A`, Visual `<Plug>`, and dispatch wiring**

- `plugin/ava-review.lua`:
  - Change `<Plug>(ava-review-toggle-agent)` mapping modes from `"n"` to `{ "n", "x" }` with description `"Toggle the coding agent panel or insert visual code reference"`.
  - Guard default `<leader>A` binding with `loaded_ava_review` config check (same pattern as `should_bind_default_reset_layout`) and `vim.fn.maparg("<leader>A", mode) == ""` for each mode in `{ "n", "x" }`.
- `lua/ava-review/keymaps.lua`:
  - Track `bound_toggle_agent_key = "<leader>A"` and add `bind_toggle_agent_key(config)` called from `M.bind_global_keys(config)`: for each mode in `{ "n", "x" }`, delete `bound_toggle_agent_key` only if `existing.rhs == "<Plug>(ava-review-toggle-agent)"`, then bind `config.keys.toggle_agent` in `"n"` and `"x"` when non-empty string.
  - Update `bind_session_keys` to bind `keys.toggle_agent` in `{ "n", "x" }`.
- `lua/ava-review/init.lua`:
  - Update doc comments on `M.defaults.keys` and `M.bind_global_keys` to include `toggle_agent = "<leader>A"`.
- `lua/ava-review/commands/dispatch.lua`:
  - In `dispatch_optional_arg_subcommand` for `subcommand == "agent"`: when `type(command_options) == "table" and tonumber(command_options.range) and command_options.range > 0`, build `selection = require("ava-review.agent.reference").capture_range_selection(command_options.line1, command_options.line2)` and pass `(arg_or_nil, selection)` to `session.agent_current`.
  - In `M.action`: handle `name == "toggle_agent"` by calling `require("ava-review.agent.reference").capture_visual_selection()` and forwarding `(nil, selection)` to `session.agent_current`.
- `lua/ava-review/session/commands.lua`:
  - Update `session_module.agent_current(agent_kind, selection)` to call `require("ava-review.agent").toggle_or_insert(agent_kind, selection)` (removing the `"no pull request is open in this tab"` rejection and redundant local `find_agent_session`).

- [ ] **Step 4: Run tests to verify GREEN**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/session_shortcuts_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua
```
Expected: all 4 specs pass (`: ok`).

- [ ] **Step 5: Commit Task 3**

```bash
git add plugin/ava-review.lua lua/ava-review/keymaps.lua lua/ava-review/init.lua lua/ava-review/commands/dispatch.lua lua/ava-review/session/commands.lua tests/lua/command_spec/surface.lua tests/lua/command_spec/dispatch.lua tests/lua/session_shortcuts_spec.lua tests/lua/shortcut_conventions_spec.lua
git commit -m "feat(keymaps): bind <leader>A globally in normal and visual modes"
```

---

### Task 4: Command Palette Parity Outside Reviews and Full Visual Integration

**Files:**
- Modify: `lua/ava-review/commands/schema/init.lua`
- Modify: `lua/ava-review/commands/schema/predicates.lua`
- Modify: `lua/ava-review/tui/context.lua`
- Modify: `tests/lua/palette_and_open_picker_spec/palette.lua`
- Modify: `tests/lua/palette_and_open_picker_spec/filtering.lua`
- Modify: `tests/lua/palette_and_open_picker_spec/session_integration.lua`
- Modify: `tests/lua/agent_standalone_spec.lua`

**Interfaces:**
- Consumes: `ava-review.agent.find_target_for_current(false)`, `ava-review.agent.{is_open,has_live_agent}`, global `<leader>A` keymap from Task 3.
- Produces:
  - Command Palette exposes `"Coding Agent Panel" [agent]` outside review sessions, skipping the provider step when a live standalone agent exists in the current tab, while preserving read-only crashed-review-tab gating.

- [ ] **Step 1: Write failing tests in `palette_and_open_picker_spec/` and `agent_standalone_spec.lua`**

- `tests/lua/palette_and_open_picker_spec/palette.lua`:
  - Update outside-session visible IDs assertion to `{ "open", "local", "agent", "keys" }`.
  - Add test confirming `agent` command spec has `requires_session == false` and selecting `"agent"` from the palette outside a session opens the provider stepper and invokes `session.agent_current(provider)`.
- `tests/lua/palette_and_open_picker_spec/filtering.lua`:
  - Update pending checkout tab visible IDs assertion to `{ "open", "local", "agent", "close", "keys" }`.
  - Keep read-only crashed review session assertions unchanged (hidden when `is_read_only = true` and no live agent; visible when `has_live_agent = true`).
- `tests/lua/palette_and_open_picker_spec/session_integration.lua`:
  - Add test verifying a live standalone agent in a non-review tab sets `is_agent_open`/`has_live_agent` in TUI context and skips the provider stepper when selecting `"agent"` from the palette.
- `tests/lua/agent_standalone_spec.lua`:
  - Add end-to-end key-press tests pressing real `<leader>A` in Normal mode and `Vjj<leader>A` in Visual mode on a real file buffer outside a review (verifying PTY capture receives `[file:L1-L3](/abs/path:L1-L3)` with zero Enter/Tab/Ctrl+X, and second `V<leader>A` appends with a leading space without hiding the panel).
  - Add end-to-end Visual `<leader>A` inside a live review session (verifying stream buffer multi-line selection inserts the stream file link into the review agent without hiding it).

- [ ] **Step 2: Run updated specs to confirm RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_standalone_spec.lua
```
Expected: `palette_and_open_picker_spec.lua` fails because `agent` is still hidden outside sessions and `read_agent_state` returns `false, false` when `current_session == nil`.

- [ ] **Step 3: Update `commands/schema/init.lua`, `predicates.lua`, and `tui/context.lua`**

- `lua/ava-review/commands/schema/init.lua`: in `create_agent_command_spec()`, set `requires_session = false`, update `help` and option help copy to reflect both review and standalone tabs (no em dashes).
- `lua/ava-review/commands/schema/predicates.lua`: update `M.is_agent_executable(context)` to:
  ```lua
  function M.is_agent_executable(context)
      return type(context) == "table"
          and (context.has_session ~= true or context.is_read_only ~= true or context.has_live_agent == true)
  end
  ```
- `lua/ava-review/tui/context.lua`: update `read_agent_state(current_session)` to resolve `local target = current_session or agent_module.find_target_for_current(false)` (only loading `ava-review.agent` or checking `package.loaded`? Calling `require("ava-review.agent")` is fine here because `tui/context.lua` already only runs when `:AvaReview` is invoked, not on startup/statusline) and return `is_open(target)`, `has_live_agent(target)`.

- [ ] **Step 4: Run tests to verify GREEN**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_standalone_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/repo_picker_spec.lua
```
Expected: all 3 specs pass (`: ok`).

- [ ] **Step 5: Commit Task 4**

```bash
git add lua/ava-review/commands/schema/init.lua lua/ava-review/commands/schema/predicates.lua lua/ava-review/tui/context.lua tests/lua/palette_and_open_picker_spec/palette.lua tests/lua/palette_and_open_picker_spec/filtering.lua tests/lua/palette_and_open_picker_spec/session_integration.lua tests/lua/agent_standalone_spec.lua
git commit -m "feat(palette): enable Coding Agent Panel outside reviews and test visual <leader>A"
```

---

### Task 5: Cheatsheet, Documentation Updates, and Full Verification

**Files:**
- Modify: `lua/ava-review/views/cheatsheet.lua`
- Modify: `tests/lua/cheatsheet_spec.lua`
- Modify: `docs/architecture.md`
- Modify: `docs/decisions.md`
- Modify: `README.md`

**Interfaces:**
- Consumes: Completed standalone agent + Visual `<leader>A` behavior from Tasks 1-4.
- Produces: Current user and architecture documentation plus full green `just check`.

- [ ] **Step 1: Update `tests/lua/cheatsheet_spec.lua` with failing assertion for Visual `<leader>A` copy**

Assert that the cheatsheet row for `toggle_agent` (`<leader>A`) mentions both toggling the coding agent panel (inside or outside reviews) and inserting a visual code range reference.

- [ ] **Step 2: Run `cheatsheet_spec.lua` to confirm RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua
```
Expected: FAIL on missing updated `<leader>A` description.

- [ ] **Step 3: Update `lua/ava-review/views/cheatsheet.lua`, `docs/architecture.md`, `docs/decisions.md`, and `README.md`**

- `lua/ava-review/views/cheatsheet.lua`: update `configured.toggle_agent` entry description in `create_session_and_agent_section_from_keys` to `"Toggle coding agent panel anywhere, or insert visual code reference (Normal / Visual)"`.
- `docs/architecture.md`: update `plugin/ava-review.lua`, `ava-review`, `ava-review.keymaps`, `ava-review.commands.schema`, `ava-review.tui.context`, `ava-review.agent` (adding `standalone.lua` and `reference.lua` plus `enqueue_pty_insert`), and `Tests` entries.
- `docs/decisions.md`: add a concise decision section explaining standalone per-tab coding-agent hosts outside `session.by_tab`, global Normal/Visual `<leader>A` with native bracketed-paste reference links, and why `ga` remains unbound by default.
- `README.md`: update `setup({ keys = ... })` comment, `:AvaReview agent` table row, global/review keybinding tables, and add a brief note showing `xmap ga <Plug>(ava-review-toggle-agent)` for users who also want visual `ga`.

- [ ] **Step 4: Run `cheatsheet_spec.lua` and full `just check`**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua
just check
```
Expected: `cheatsheet_spec: ok` and `just check` exits `0` (fmt-check, clippy, Rust tests, and every Lua spec pass with zero warnings).

- [ ] **Step 5: Commit Task 5**

```bash
git add lua/ava-review/views/cheatsheet.lua tests/lua/cheatsheet_spec.lua docs/architecture.md docs/decisions.md README.md
git commit -m "docs: document standalone agent panel and visual <leader>A code references"
```
