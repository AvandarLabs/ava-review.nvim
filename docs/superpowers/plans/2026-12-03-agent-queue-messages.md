# Default Agent Message Queueing (`agent_queue_messages`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enable message queueing by default for both Claude Code and Codex via a toggleable `agent_queue_messages` Lua config option, injecting Codex `-c` composer keymap CLI overrides and chorded Claude `Ctrl+X Enter` warm PTY submits while preserving user config overrides.

**Architecture:** `lua/ava-review/init.lua` adds `agent_queue_messages = true` to `M.defaults`. `lua/ava-review/agent/command.lua` appends Codex `-c` overrides for `tui.keymap.composer.queue` and `tui.keymap.composer.submit` before `resume` whenever queueing is enabled and `codex_cmd` does not already configure any composer keymap key. `lua/ava-review/agent/delivery.lua` resolves warm PTY submit bytes through pure `resolve_submit_bytes(config, profile, kind)` (`"\24\r"` for Claude and `"\t"` for Codex when queueing is on; `"\r"` for both when off) and writes multi-byte chords sequentially with a bounded delay and active-target guard.

**Tech Stack:** Lua (Neovim 0.11+ headless specs via `nvim --headless -u NONE -i NONE -l` and `./scripts/test-lua.sh`), Markdown documentation, `just check`.

**Spec:** `docs/superpowers/specs/2026-12-03-agent-queue-messages-design.md`

## Global Constraints

- Pure Lua, Lua tests, and Markdown docs only: zero Rust changes and zero JSON-RPC `PROTOCOL_VERSION` changes.
- Every Lua function stays `<= 45` lines and follows repository naming conventions (`create*`, `build*`, `*From*`, `*to*`, descriptive names with no abbreviations).
- No em dashes (`—`) anywhere in comments, docs, or strings.
- Default `agent_queue_messages` is `true`; `nil` in a partial config table also defaults to `true`, and only explicit `false` disables queueing.
- Exact Codex `-c` overrides when enabled: `-c`, `'tui.keymap.composer.queue=["enter","tab"]'`, `-c`, `'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]'` placed before `resume <sessionId>`.
- Exact Claude warm PTY queue sequence when enabled: `"\24\r"` (`Ctrl+X` then `50` ms default pause overridable via `agent_chord_delay_ms`, then `\r`).
- `just check` must pass before completion.

## Review Focus

- **Partial Codex keymap override in `codex_cmd`:** Passing only one of `tui.keymap.composer.queue` or `tui.keymap.composer.submit` (or parent `tui.keymap.composer` / `tui.keymap`) via `-c` or `--config` (space or `=` form, with optional whitespace around `=`) must skip injecting BOTH default `-c` flags so Codex never fails with an ambiguous-binding error -> pinned in Task 1 (`tests/lua/agent_command_spec.lua`).
- **Codex flag placement before `resume` for both string and argv-table `codex_cmd`:** Injected `-c` flags must precede `resume <sessionId>` whether `codex_cmd` is a plain string, a quoted flag string, or an argv table -> pinned in Task 1 (`tests/lua/agent_command_spec.lua`).
- **Agent exiting mid-chord during warm Claude delivery:** If `agent_state.exited` flips `true` (or the session closes) between writing `"\24"` and `"\r"`, the second write and `on_submitted` must be skipped and `is_delivering` released cleanly -> pinned in Task 2 (`tests/lua/agent_delivery_spec.lua`).
- **Strict FIFO serialization across back-to-back chorded Claude dispatches:** A second dispatch arriving while the first is awaiting paste settlement or mid-chord must not start pasting until after the first dispatch's trailing `"\r"` completes -> pinned in Task 2 (`tests/lua/agent_delivery_spec.lua`).
- **Consistent `agent_queue_messages` tri-state (`nil`, `true`, `false`) across launch and delivery:** Omitting `agent_queue_messages` behaves identically to `true`, while `false` simultaneously omits Codex `-c` overrides and switches warm PTY submit bytes to `"\r"` for both Claude and Codex -> pinned in Tasks 1, 2, and 3.

---

## File Structure

- **Modify:** `lua/ava-review/init.lua` - add `agent_queue_messages = true` to `M.defaults`.
- **Modify:** `lua/ava-review/agent/command.lua` - detect explicit Codex composer keymap `-c`/`--config` flags and append default queue/submit `-c` pairs before `resume`.
- **Modify:** `lua/ava-review/agent/delivery.lua` - add `resolve_submit_bytes(config, profile, kind)`, `get_chord_delay_ms(config)`, and sequential chord writing with active-target guard in `paste_and_submit`.
- **Modify:** `lua/ava-review/agent/init.lua` - re-export `M.resolve_submit_bytes = delivery.resolve_submit_bytes`.
- **Modify:** `tests/lua/agent_command_spec.lua` - unit tests for Codex `-c` queue/submit defaults, `agent_queue_messages = false`, and explicit `codex_cmd` override detection.
- **Modify:** `tests/lua/agent_delivery_spec.lua` - unit tests for `resolve_submit_bytes`, `get_chord_delay_ms`, chorded `\24` -> `\r` delivery, FIFO serialization, mid-chord exit abort, and opt-out `\r`.
- **Modify:** `tests/lua/agent_spec.lua` and `tests/lua/agent_spec/launch_and_send.lua` - end-to-end PTY verification for default queueing (`\24\r` on Claude, `-c` flags on Codex) and `agent_queue_messages = false`.
- **Modify:** `README.md`, `docs/architecture.md`, `docs/decisions.md` - document `agent_queue_messages`, Codex `-c` overrides (and idle `!` shell-command note), and Claude `Ctrl+X Enter` warm PTY delivery.

---

### Task 1: Add `agent_queue_messages` default and Codex `-c` keymap overrides

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/init.lua:20-35`
- Modify: `lua/ava-review/agent/command.lua:128-171`
- Test: `tests/lua/agent_command_spec.lua:93-183`

**Interfaces:**
- Consumes: `command.parse_command_argv(command_spec, fallback)` in `lua/ava-review/agent/command.lua`.
- Produces:
  - `require("ava-review").defaults.agent_queue_messages` (`boolean`, default `true`) in `lua/ava-review/init.lua`.
  - Updated `command.create_launch_argv_from_plan(config, worktree, launch_plan, home_directory, initial_prompt)` in `lua/ava-review/agent/command.lua` that appends Codex `-c` queue/submit overrides unless `config.agent_queue_messages == false` or `codex_cmd` already sets a `tui.keymap.composer.*` / `tui.keymap` key.

- [ ] **Step 1: Write failing tests in `tests/lua/agent_command_spec.lua`**

Update the two existing Codex argv assertions in `tests/lua/agent_command_spec.lua` (lines 94-101 and 171-181) to expect the default `-c` queue/submit flags before `resume`, and add a new test function `test_codex_launch_argv_applies_queue_overrides_unless_disabled_or_overridden()` covering:
- `require("ava-review").defaults.agent_queue_messages == true`.
- Fresh Codex launch with `{ codex_cmd = "codex" }` (`agent_queue_messages` omitted) and with `{ codex_cmd = "codex", agent_queue_messages = true }` produces `{ "codex", "-c", 'tui.keymap.composer.queue=["enter","tab"]', "-c", 'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]' }`.
- Resumed Codex launch with `{ codex_cmd = "codex --model o3" }` places both `-c` pairs after `--model o3` and before `resume <session_id>`.
- `agent_queue_messages = false` produces `{ "codex" }` (fresh) and `{ "codex", "resume", session_id }` (resumed) with zero `-c` flags injected.
- Explicit overrides in `codex_cmd` (both string and argv-table forms) skip BOTH injected `-c` pairs:
  - `"codex -c tui.keymap.composer.queue=tab"`
  - `"codex --config=tui.keymap.composer.submit=enter"`
  - `{ "codex", "-c", 'tui.keymap.composer.queue = ["tab"]' }`
  - `{ "codex", "--config", "tui.keymap.composer={}" }`
  - `{ "codex", "-c=tui.keymap={}" }`
- Unrelated `-c` flags in `codex_cmd` (such as `"codex -c model=\"o3\""`) still receive both default queue/submit `-c` pairs.
- Claude argv is untouched by `agent_queue_messages = true` and `agent_queue_messages = false`.

- [ ] **Step 2: Run `agent_command_spec.lua` to verify RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_command_spec.lua
```
Expected: FAIL on missing `agent_queue_messages` default and missing Codex `-c` flags.

- [ ] **Step 3: Add `agent_queue_messages = true` in `lua/ava-review/init.lua` and Codex `-c` override helpers in `lua/ava-review/agent/command.lua`**

In `lua/ava-review/init.lua`, add `agent_queue_messages = true` directly below `codex_cmd = "codex"` with a clear comment explaining Claude warm PTY queueing, Codex `-c` overrides, and `false` opt-out.

In `lua/ava-review/agent/command.lua`:
- Define `CODEX_QUEUE_KEYMAP_ARGS = { "-c", 'tui.keymap.composer.queue=["enter","tab"]', "-c", 'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]' }` and `CODEX_COMPOSER_KEYMAP_KEYS = { ["tui.keymap"] = true, ["tui.keymap.composer"] = true, ["tui.keymap.composer.queue"] = true, ["tui.keymap.composer.submit"] = true }`.
- Add small helpers (`extract_codex_config_key(expression)`, `argv_overrides_codex_composer_keymap(argv)`, and `append_configured_codex_flags(argv, config)`), each `<= 45` lines:
  - Scan `argv` for `-c` / `--config` followed by `argv[index + 1]`, or `-c=` / `--config=` inline tokens.
  - Extract the trimmed key before the first `=` and check `CODEX_COMPOSER_KEYMAP_KEYS[key]`.
  - In `append_configured_codex_flags(argv, config)`, append `CODEX_QUEUE_KEYMAP_ARGS` only when `config.agent_queue_messages ~= false` and `not argv_overrides_codex_composer_keymap(argv)`.
- Call `append_configured_codex_flags(argv, active_config)` in the `kind == "codex"` branch of `M.create_launch_argv_from_plan` before appending `{ "resume", plan.sessionId }`.

- [ ] **Step 4: Run `agent_command_spec.lua` to verify GREEN pass**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_command_spec.lua
```
Expected: `agent_command_spec: ok` (exit code 0).

- [ ] **Step 5: Commit Task 1**

```bash
git add lua/ava-review/init.lua lua/ava-review/agent/command.lua tests/lua/agent_command_spec.lua
git commit -m "feat(agent): add agent_queue_messages config and Codex keymap CLI overrides"
```

---

### Task 2: Add `resolve_submit_bytes` and chorded Claude warm PTY delivery

help-me-pick: implement L2 (hours=0.75 cause=known material=familiar stakes=low verified=yes)

**Files:**
- Modify: `lua/ava-review/agent/delivery.lua:10-49`, `106-130`
- Modify: `lua/ava-review/agent/init.lua:15-22`
- Test: `tests/lua/agent_delivery_spec.lua:12-249`

**Interfaces:**
- Consumes: `ava-review.config.agent_queue_messages` (`boolean`, default `true`) from Task 1 and optional `ava-review.config.agent_chord_delay_ms` (`number|nil`).
- Produces:
  - `delivery.resolve_submit_bytes(config, profile, kind) -> string` (re-exported as `agent.resolve_submit_bytes`).
  - `delivery.get_chord_delay_ms(config) -> number` (defaults to `50`).
  - `delivery.profile_to_submit_bytes(profile) -> string` preserved unchanged for pure profile translation.
  - Sequential chord writer in `paste_and_submit` writing `"\24"` then `"\r"` separated by `get_chord_delay_ms(config)` with `is_active_target` guard and preserved `is_delivering` serialization.

- [ ] **Step 1: Write failing tests in `tests/lua/agent_delivery_spec.lua`**

Add assertions to `test_paste_submit_sequence_wraps_bracketed_paste_and_detects_visual_mode`:
- `delivery.resolve_submit_bytes({}, { submitKey = "enter" }, "claude") == "\24\r"`
- `delivery.resolve_submit_bytes({ agent_queue_messages = true }, { submitKey = "enter" }, "claude") == "\24\r"`
- `delivery.resolve_submit_bytes({ agent_queue_messages = false }, { submitKey = "enter" }, "claude") == "\r"`
- `delivery.resolve_submit_bytes({}, { submitKey = "tab" }, "codex") == "\t"`
- `delivery.resolve_submit_bytes({ agent_queue_messages = true }, { submitKey = "enter" }, "codex") == "\t"`
- `delivery.resolve_submit_bytes({ agent_queue_messages = false }, { submitKey = "tab" }, "codex") == "\r"`
- `delivery.get_chord_delay_ms({}) == 50` and `delivery.get_chord_delay_ms({ agent_chord_delay_ms = 10 }) == 10`
- `require("ava-review.agent").resolve_submit_bytes == delivery.resolve_submit_bytes`.

Update the existing warm Claude delivery assertions in `test_pty_dispatch_waits_for_readiness_or_flushes_on_fallback_timer` and `test_vim_mode_switches_to_insert_before_paste_and_aborts_on_exit` to pass `agent_chord_delay_ms = 10` in `ava-review.setup(...)` and expect default chorded Claude writes (`paste`, `"\24"`, `"\r"`), plus add explicit sub-tests for:
- Back-to-back warm Claude dispatches under default queueing serialize strictly as 6 writes (`paste1`, `"\24"`, `"\r"`, `paste2`, `"\24"`, `"\r"`).
- Mid-chord exit guard: when `agent_state.exited = true` flips after `"\24"` is written and before the chord timer fires, `"\r"` is skipped, `on_submitted` does not fire, and `is_delivering` resets to `false`.
- `agent_queue_messages = false`: warm Claude and warm Codex dispatches write 2 chunks (`paste`, `"\r"`); Codex with `agent_queue_messages = true` writes 2 chunks (`paste`, `"\t"`).

- [ ] **Step 2: Run `agent_delivery_spec.lua` to verify RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_delivery_spec.lua
```
Expected: FAIL on missing `delivery.resolve_submit_bytes` / `delivery.get_chord_delay_ms`.

- [ ] **Step 3: Implement `resolve_submit_bytes`, `get_chord_delay_ms`, and chorded submit writing in `lua/ava-review/agent/delivery.lua` and re-export in `lua/ava-review/agent/init.lua`**

In `lua/ava-review/agent/delivery.lua`:
- Add `local DEFAULT_CHORD_DELAY_MS = 50`.
- Add `M.resolve_submit_bytes(config, profile, kind)`:
  - `active_config = type(config) == "table" and config or jpr().config`.
  - If `active_config.agent_queue_messages == false`, return `"\r"`.
  - Resolve `effective_kind` from non-empty `kind`, else `profile.kind`, else `active_config.agent`.
  - Return `"\24\r"` for `"claude"`, `"\t"` for `"codex"`, else `M.profile_to_submit_bytes(profile)`.
- Add `M.get_chord_delay_ms(config)`: returns `active_config.agent_chord_delay_ms` when it is a number `>= 0`, else `DEFAULT_CHORD_DELAY_MS`.
- Extract helper `write_submit_and_finish(session, agent_state, dispatch, on_submitted)` (keeping every function `<= 45` lines):
  - Calls `M.resolve_submit_bytes(jpr().config, dispatch.profile, agent_state.kind)`.
  - If `#submit_bytes <= 1`, writes `submit_bytes`, scrolls, runs `on_submitted`, and calls `finish_dispatch`.
  - If `#submit_bytes > 1`, writes `submit_bytes:sub(1, 1)`, defers by `M.get_chord_delay_ms(jpr().config)`, re-checks `is_active_target(session, agent_state)`, writes `submit_bytes:sub(2)`, scrolls, runs `on_submitted`, and calls `finish_dispatch`.
- Call `write_submit_and_finish` from `paste_and_submit`'s settle timer callback.

In `lua/ava-review/agent/init.lua`:
- Re-export `M.resolve_submit_bytes = delivery.resolve_submit_bytes`.

- [ ] **Step 4: Run `agent_delivery_spec.lua` to verify GREEN pass**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_delivery_spec.lua
```
Expected: `agent_delivery_spec: ok` (exit code 0).

- [ ] **Step 5: Commit Task 2**

```bash
git add lua/ava-review/agent/delivery.lua lua/ava-review/agent/init.lua tests/lua/agent_delivery_spec.lua
git commit -m "feat(agent): send chorded Ctrl+X Enter on Claude and toggleable submit bytes"
```

---

### Task 3: Update integration specs and documentation

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `tests/lua/agent_spec.lua:48-59`
- Modify: `tests/lua/agent_spec/launch_and_send.lua:30-45`, `138-168`
- Modify: `README.md:40-52`
- Modify: `docs/architecture.md:328`, `346`
- Modify: `docs/decisions.md:1113-1127`

**Interfaces:**
- Consumes: Task 1 (`ava-review.defaults.agent_queue_messages`, Codex `-c` launch argv) and Task 2 (`agent.resolve_submit_bytes`, chorded Claude PTY submit).
- Produces: End-to-end Lua integration coverage and updated `README.md`, `docs/architecture.md`, and `docs/decisions.md`.

- [ ] **Step 1: Update `tests/lua/agent_spec.lua` and `tests/lua/agent_spec/launch_and_send.lua` and verify behavior**

- In `tests/lua/agent_spec.lua`: add `agent_chord_delay_ms = 10` to `setup_session_environment()` so the integration suite runs fast.
- In `tests/lua/agent_spec/launch_and_send.lua`:
  - Update fresh/resume Codex argv assertions (lines 30-35 and 58-61) to assert the default `-c` queue/submit flags, and add an assertion that `{ agent = "codex", codex_cmd = "codex", agent_queue_messages = false }` omits them.
  - Assert `agent.resolve_submit_bytes({ agent_queue_messages = true }, { submitKey = "enter" }, "claude") == "\24\r"` and `agent.resolve_submit_bytes({ agent_queue_messages = false }, { submitKey = "tab" }, "codex") == "\r"`.
  - Update warm send and prepass PTY capture assertions (lines 153-165) to verify `"\27[200~Review local thread loc-1\27[201~\24\r"` and `"\27[200~Run pre-pass review\27[201~\24\r"` under default `agent_queue_messages = true`.
  - Add a warm send check after setting `ava-review.config.agent_queue_messages = false` (then restoring `true`) verifying the PTY capture receives plain `"\27[200~...\27[201~\r"`.

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua
```
Expected: `agent_spec: ok` (exit code 0).

- [ ] **Step 2: Update `README.md`, `docs/architecture.md`, and `docs/decisions.md`**

- `README.md`: add `-- agent_queue_messages = true` in the `opts` snippet with a concise comment explaining default queueing (`Ctrl+X Enter` / `chat:queueSubmit` on Claude Code v2.1.247+, `-c` composer keymap overrides + `Tab` on Codex; set `false` for standard/steering `Enter`; for manual `Enter` queueing in Claude Code, bind `"enter": "chat:queueSubmit"` in `~/.claude/keybindings.json`).
- `docs/architecture.md`: add `agent_queue_messages` to the `ava-review` config row and describe Codex `-c` composer keymap defaults and toggleable chorded Claude `Ctrl+X Enter` / Codex `Tab` / `Enter` delivery in the `ava-review.agent` row.
- `docs/decisions.md`: update the coding-agent orchestration ADR (`## Built-in :terminal with on-demand toggleterm.nvim hooks, hybrid cold/warm auto-submit, and confirmed review shortcuts`) to document `agent_queue_messages = true`, Codex `-c` overrides (`queue=["enter","tab"]`, `submit=["ctrl-enter","ctrl-x ctrl-s"]`, deferred if `codex_cmd` configures composer keymaps, plus the idle `!` shell-command note), and Claude chorded `\24\r` (`Ctrl+X Enter`) warm delivery without bumping `PROTOCOL_VERSION`.

- [ ] **Step 3: Run the full workspace check suite**

Run:
```bash
just check
```
Expected: formatting, clippy, Rust tests, and all Lua specs pass with exit code 0.

- [ ] **Step 4: Commit Task 3**

```bash
git add tests/lua/agent_spec.lua tests/lua/agent_spec/launch_and_send.lua README.md docs/architecture.md docs/decisions.md
git commit -m "test,docs(agent): cover agent_queue_messages end-to-end and update docs"
```

---

## Final Review

help-me-pick: bug-hunting-and-code-review L3 (hours=0.5 cause=known material=familiar stakes=low verified=yes)

- Run `/avandar-code-review`, fix any violations, verify `just check`, and commit review fixes on `feat/agent-queue-messages`.
- Run full `/diff-review` (Initial mode), copy `.difit/<stem>-walkthrough.md` to `docs/code-walkthroughs/2026-12-03_agent-queue-messages.md`, verify `just check`, and commit before asking for full-branch human review.
