# Standalone Coding Agent Panel and Visual Code-Range Insertion

**Date:** 2026-12-10
**Branch:** `feat/standalone-agent-panel`
**Scope:** Small change (Neovim Lua adapter, specs, and docs; no Rust or RPC changes)

## Intent and Why

Today `<leader>A` and `:AvaReview agent` only work inside an active pull-request or local review tab because they bind only on review buffers and launch through the review daemon's `prepareAgentLaunch` RPC. Reviewers also want to press `<leader>A` outside any review to chat with Claude or Codex about the current codebase, and to visually highlight lines and press `<leader>A` to insert a `file:line` reference into the agent prompt without submitting it.

## Goals, Non-Goals, and Anti-Goals

### Goals
- Make `<leader>A` (`keys.toggle_agent`) work globally in Normal and Visual modes, both inside and outside review sessions, routed through `<Plug>(ava-review-toggle-agent)`.
- Launch a per-tab standalone coding-agent panel (rooted at the tab's `vim.fn.getcwd()`) when no review session is active in the tab, reusing all configured agent settings (`agent`, `claude_cmd`, `claude_model`, `claude_effort`, `codex_cmd`, `agent_queue_messages`, `agent_direction`, `agent_width`, `agent_load_toggleterm`).
- Preserve hide-without-quitting semantics (`<leader>A`, `:q`, `<C-q>`, `<M-q>`, `toggleterm`'s `open_mapping`), breakout-tab toggling, width reconciliation (`views.layout`), and `TabClosed` / `VimLeavePre` cleanup.
- Support visual code-range insertion natively in `ava-review.nvim`: in Visual mode, `<leader>A` (and `:'<,'>AvaReview agent`) captures the selected line range, exits Visual mode, opens and focuses the tab's agent panel (review or standalone), and bracketed-pastes `[basename:L1-L2](/abs/path:L1-L2)` (or `:L1` for a single line) without submitting, prepending `" "` when appending to an already-live agent.
- Support `:AvaReview agent [claude|codex]` and the Command Palette's `"Coding Agent Panel"` entry outside a review.
- Keep `docs/architecture.md`, `docs/decisions.md`, `README.md`, and `:AvaReview keys` current.

### Non-Goals
- Persisting or resuming standalone agent conversation IDs across Neovim restarts.
- Binding visual `ga` as a plugin default (it collides with Vim's built-in `ga`; users may map `xmap ga <Plug>(ava-review-toggle-agent)`).
- Editing personal Neovim dotfiles outside this repository.
- Changing Rust crates or JSON-RPC `PROTOCOL_VERSION` (remains `16`).

### Anti-Goals
- Registering standalone tabs inside `ava-review.session.by_tab` or returning them from `session.current()` (which would leak into `statusline()`, review-only commands, `<C-w>=`, and `:tabnew` cloning).
- Exporting `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, or `AVA_REVIEW_COMPARISON` into standalone agent processes.
- Auto-submitting pasted visual references (never send Enter, Tab, or Ctrl+X).
- Leaking background standalone agent jobs after `:tabclose` or Neovim exit.

## Constraints

- **Four-tier shortcut convention (`AGENTS.md`, `tests/lua/shortcut_conventions_spec.lua`):** `<leader>A` is already an approved Tier 2 leader key (`toggle_agent`). Keep `<Plug>(ava-review-toggle-agent)` parity, honor `setup({ keys = { toggle_agent = false | "<custom>" } })` cleanly without deleting unrelated user mappings, and preserve `plugin/ava-review.lua` reload safety after `setup()`.
- **Command Palette parity (`AGENTS.md`):** `:AvaReview agent [claude|codex]` remains registered in `lua/ava-review/commands/schema/` with smart defaults and executable filtering.
- **Code style (`AGENTS.md`):** Short functions (`<= 45` lines), descriptive names, no em dashes, red/green TDD.

## Approaches

| Approach | Summary | Tradeoffs |
| --- | --- | --- |
| **1. Standalone per-tab host + shared agent/delivery pipeline (Selected)** | Add `lua/ava-review/agent/standalone.lua` (`by_tab[tab]` with `is_standalone = true`, `TabClosed`/`VimLeavePre` cleanup, and `views.layout.attach`), reuse `agent/{init,command,terminal,window,delivery}` directly with a direct-launch branch for standalone hosts, add `lua/ava-review/agent/reference.lua` for visual link formatting, and add a non-submitting `enqueue_pty_insert` path in `agent/delivery.lua`. | **Pros:** Zero terminal/layout/toggleterm duplication; review `session.by_tab` stays completely isolated; visual paste shares the `\x1b[?2004h` readiness gate, serialized queue, and Claude Vim-mode `VISUAL` `<Esc>` guard with zero polling.<br>**Cons:** Adds small `is_standalone` guards in `agent/init.lua` and `agent/terminal.lua` and a dedicated cleanup augroup in `standalone.lua`. |
| **2. Standalone mode inside `session.by_tab`** | Store `{ mode = "standalone", client = nil }` in `session.by_tab`. | **Pros:** Single tab map.<br>**Cons:** Leaks into every `session.current()` caller (`statusline()`, `<C-w>=`, `tui/context.lua`, `:AvaReview sync`/`close`/`comment`, `:tabnew` cloning), inviting regressions. |
| **3. Separate standalone terminal module + timer-polled paste** | Build a parallel terminal lifecycle and poll every 50 ms for idle PTY paste. | **Pros:** Minimal edits to review `agent/` files.<br>**Cons:** Duplicates window/toggleterm/breakout logic and risks racing with `delivery.lua`'s dispatch queue. |

**Why Approach 1:** It matches the user's choices (native visual `<leader>A` + per-tab standalone agents), preserves strict isolation between review sessions and ordinary tabs, and reuses the tested terminal and PTY delivery machinery without polling.

## Design

### 1. Standalone Per-Tab Host (`lua/ava-review/agent/standalone.lua`)
- Tracks `M.by_tab[tab] = { tab = tab, worktree = vim.fn.getcwd(), is_standalone = true, agent = nil }`.
- `M.find_for_current()` returns the host owning the current terminal buffer (supporting breakout tabs) or `M.by_tab[vim.api.nvim_get_current_tabpage()]`.
- `M.get_or_create_for_tab(tab)` lazily creates the host for `tab`, attaches `ava-review-standalone-agent` `TabClosed` and `VimLeavePre` cleanup autocmds once, and attaches `ava-review.views.layout.attach(host)` so split widths reconcile on window topology changes.
- `M.close_tab(tab)` stops the live agent job/buffer via `agent.close(host)`, detaches `views.layout`, and clears `M.by_tab[tab]`. `M.close_all()` stops all live standalone jobs on `VimLeavePre`.
- Standalone hosts never touch `ava-review.session.by_tab`.

### 2. Target Resolution and Direct Launch (`lua/ava-review/agent/init.lua`, `lua/ava-review/agent/terminal.lua`)
- `agent.find_target_for_current(should_create)` resolves the active review session first (including a review agent's breakout tab), then an existing standalone host (including its breakout tab), and finally `standalone.get_or_create_for_tab(current_tab)` when `should_create == true`.
- In `agent.ensure_open(target, on_ready, options_or_kind)`:
  - For review sessions: unchanged (`prepareAgentLaunch` RPC + `create_agent_env_from_session`).
  - For `target.is_standalone == true`: refresh `target.worktree = vim.fn.getcwd()` before spawning a fresh process, skip `prepareAgentLaunch`, build argv via `command.create_launch_argv_from_plan(config, target.worktree, { kind = selected_agent })` (no `--session-id` / `--resume`), pass `env = nil` (no `AVA_REVIEW_*` variables), spawn via `terminal.spawn`, and immediately invoke `on_ready(agent_state)`.
- In `agent/terminal.lua:bind_agent_buffer_keys`: bind `toggle_agent` (`<leader>A`) to `on_toggle_hide` on every agent buffer; bind `toggle_panel` (`gP`) only when `not session.is_standalone`.

### 3. Visual Selection Reference and Non-Submitting PTY Insert (`lua/ava-review/agent/reference.lua`, `lua/ava-review/agent/delivery.lua`)
- `reference.capture_visual_selection()` reads `v` and `.` line bounds, current buffer metadata (`buf`, `bufname`, `buftype`, `base_path = vim.b[buf].ava_review_base_path`), exits Visual mode via `<Esc>`, and returns the selection table (or `nil` outside Visual mode).
- `reference.capture_range_selection(line1, line2)` creates the same selection table for explicit Ex ranges (`:'<,'>AvaReview agent`).
- `reference.build_reference_link(absolute_path, first_line, last_line)` sorts line bounds, formats `[basename:L1](/abs/path:L1)` or `[basename:L1-L2](/abs/path:L1-L2)`, escapes `[`/`]` in the label, and percent-encodes space, tab, `(`, and `)` in the target.
- `reference.build_from_selection(target, selection)` resolves:
  1. Real file buffers (`buftype == ""`, non-empty `bufname`, not `ava-review://`) via normalized `:p`.
  2. Review split base buffers (`selection.base_path`) joined with `target.worktree`.
  3. Review diff stream buffers (`target.stream.buffers` matching `selection.buf`) by grouping contiguous file targets across `layout.targets[line1..line2]` and joining links with `" "`.
  4. Otherwise returns `nil`.
- `reference.build_insertion_text(link, should_append)` prepends `" "` when `should_append` is true (live agent already running) and returns `link` alone on a fresh launch.
- `delivery.enqueue_pty_insert(target, agent_state, text, on_inserted)` enqueues a non-submitting entry (`submit = false`) onto `agent_state.pending_dispatches`. It shares `delivery.lua`'s readiness gate (`\27[?2004h` + fallback timer), serialized delivery queue, Claude Vim-mode `VISUAL` `<Esc>` guard, and `build_bracketed_paste_from_prompt`, then skips submit bytes/delays, scrolls to bottom, and completes.
- `agent.toggle_or_insert(agent_kind, selection)`:
  - Without `selection`: calls `M.toggle(target, agent_kind)`.
  - With `selection`: resolves the reference first; if `nil`, notifies warning `"no file reference for this selection"` and returns without toggling or hiding the panel. Otherwise records `was_live = M.has_live_agent(target)`, ensures the panel is open and focused (`focus = true`), and calls `delivery.enqueue_pty_insert(target, agent_state, text)`.

### 4. Global Keymaps, Command Dispatch, and Palette Parity
- **`plugin/ava-review.lua`:** Define `<Plug>(ava-review-toggle-agent)` for `{ "n", "x" }`. Bind default `<leader>A` globally in `"n"` and `"x"` when unbound and not disabled/remapped by `setup()` (matching `reset_layout` / `palette` reload safety).
- **`lua/ava-review/keymaps.lua`:** Manage global `n` and `x` `toggle_agent` bindings inside `bind_global_keys(config)` (removing previous plugin-owned mappings on remap/disable without touching unrelated user mappings). Bind `toggle_agent` in `{ "n", "x" }` inside `bind_session_keys` so review buffers remain `nowait` in both modes.
- **`lua/ava-review/commands/dispatch.lua` and `lua/ava-review/session/commands.lua`:**
  - `action("toggle_agent")` captures visual selection (if in Visual mode) and invokes `session.agent_current(nil, selection)`.
  - `:AvaReview agent [claude|codex]` passes `reference.capture_range_selection(command_options.line1, command_options.line2)` when `command_options.range and command_options.range > 0`.
  - `session.agent_current(agent_kind, selection)` delegates to `agent.toggle_or_insert(agent_kind, selection)`.
- **`lua/ava-review/commands/schema/init.lua`, `predicates.lua`, `tui/context.lua`:**
  - Set `requires_session = false` on the `agent` command spec and update its help text to cover standalone and review use.
  - Update `predicates.is_agent_executable(context)` to allow non-session tabs while keeping crashed read-only review tabs without a live agent gated (`context.has_session ~= true or context.is_read_only ~= true or context.has_live_agent == true`).
  - Update `tui/context.lua:read_agent_state` to inspect `agent.find_target_for_current(false)` so the Command Palette skips the provider step when a live standalone agent already exists in the current tab.
- **Docs and Cheatsheet:** Update `lua/ava-review/views/cheatsheet.lua`, `docs/architecture.md`, `docs/decisions.md`, and `README.md`.

## Left to the Builder

- Exact helper decomposition keeping all functions `<= 45` lines.
- Test coverage across unit and headless Neovim specs: `reference` formatting/stream grouping, non-submitting PTY insert readiness/queueing, standalone per-tab lifecycle/cwd/isolation/cleanup, global `n`/`x` `<leader>A` keymap overrides/disables/reload safety, Command Palette visibility outside sessions, and visual `<leader>A` in both standalone and review tabs.
