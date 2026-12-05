# Agent Default Message Queueing (`agent_queue_messages`) Design

## Intent and Why

During a pull-request review, reviewers regularly send follow-up threads (`:AvaReview send`, `:AvaReview prepass`, conflict resolution prompts) or type notes into `:AvaReview agent` while the coding agent is mid-turn. By default, Codex treats `Enter` as mid-turn steering (`features.steer` is always enabled) and Claude Code's `Enter` (`chat:submit`) delivers plain messages between tool calls inside the active turn.

This change makes queueing the default behavior when starting and delivering messages to coding agents, overrides global Codex configuration via CLI flags where supported, and keeps the entire behavior toggleable and overridable from the user's Lua plugin config (`require("ava-review").setup(...)`).

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Add `agent_queue_messages = true` to `M.defaults` in `lua/ava-review/init.lua` so queueing is on by default and setting `agent_queue_messages = false` restores standard/steering submit behavior for both agents.
  - Inject Codex CLI config overrides in `lua/ava-review/agent/command.lua` when `agent_queue_messages` is enabled (`-c 'tui.keymap.composer.queue=["enter","tab"]'` and `-c 'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]'`), placed before any `resume <sessionId>` subcommand so manual `Enter` and `Tab` both queue (and submit when idle) while `Ctrl+Enter` / `Ctrl+X Ctrl+S` steer, overriding `~/.codex/config.toml`.
  - Respect explicit user CLI overrides in `codex_cmd`: skip injecting both default keymap `-c` flags whenever `codex_cmd` already passes `-c` or `--config` for `tui.keymap.composer.queue`, `tui.keymap.composer.submit`, `tui.keymap.composer`, or `tui.keymap`.
  - Route warm PTY prompt delivery in `lua/ava-review/agent/delivery.lua` through a pure `resolve_submit_bytes(config, profile, kind)` helper:
    - `agent_queue_messages ~= false`: Claude sends `"\24\r"` (`Ctrl+X Enter`, Claude Code's `chat:queueSubmit` action, v2.1.247+), Codex sends `"\t"` (`Tab`), and other kinds fall back to `profile_to_submit_bytes(profile)`.
    - `agent_queue_messages == false`: both Claude and Codex send `"\r"` (`Enter`).
  - Deliver multi-byte chord submit sequences (`"\24\r"`) as two sequential `chansend` writes (`"\24"`, pause `CHORD_KEY_DELAY_MS` = `50` ms with `agent_chord_delay_ms` config override, re-verify `is_active_target`, then `"\r"`) while holding `agent_state.is_delivering = true`, preventing same-tick chord-wait races in Claude Code and preserving strict FIFO serialization.
  - Keep Rust code and JSON-RPC `PROTOCOL_VERSION` unchanged.
  - Cover all cases with Lua unit/integration tests and update `README.md`, `docs/architecture.md`, and `docs/decisions.md`.
- **Non-Goals:**
  - Passing a CLI flag, `--settings` key, or environment variable to Claude Code to override manual `Enter` queueing: verified against Claude Code v2.1.330 (`--help`, CLI reference, Settings reference, and Env Vars reference), none exists.
  - Editing `~/.claude/keybindings.json` or isolating `CLAUDE_CONFIG_DIR` (which would break auth, transcripts for `--resume`/`--session-id`, settings, MCP servers, and plugins).
  - Intercepting `<CR>` in Neovim Terminal mode inside the agent buffer (which would break Claude Code permission prompts, `/model` pickers, and footer lists).
  - Adding separate `claude_args` / `codex_args` options: existing `claude_cmd` / `codex_cmd` already accept command strings with flags or argv lists, matching `claude_model` / `claude_effort`.
- **Anti-Goals:**
  - Injecting only `tui.keymap.composer.queue` without `tui.keymap.composer.submit` in Codex (fails startup with exit code 1: `Ambiguous tui.keymap.app bindings`).
  - Rebinding `Tab` to steer in Codex (reverses muscle memory and contradicts `AgentProfile`'s `SubmitKey::Tab`).

## Approaches Considered

1. **Delivery-level toggle (`agent_queue_messages = true`) + Codex `-c` composer keymap CLI overrides keeping `Tab` in `queue` (Chosen):**
   - Delivers queued submits (`Ctrl+X Enter` for Claude, `Tab` for Codex) for all plugin-sent prompts by default, while overriding `~/.codex/config.toml` via `-c` so manual `Enter` in Codex also queues (and `Tab` keeps queueing, with `Ctrl+Enter` / `Ctrl+X Ctrl+S` to steer, matching Claude Code's `chat:sendNow` shortcuts).
   - Verified locally against `codex` v0.172.0 (`-c` flags accepted cleanly before `resume` with zero keymap conflicts) and against `openai/codex` `chat_composer.rs` (confirming `composer.queue` submits normally when idle and queues when a turn is active).
   - Clean opt-out via `agent_queue_messages = false` or explicit `-c` flags in `codex_cmd`; zero Rust protocol changes.
2. **Delivery-level toggle only (no Codex `-c` CLI override):**
   - Rejected because Codex supports clean per-launch `-c` config overrides, so omitting them would leave manual `Enter` in Codex steering against user intent.
3. **Swap `queue="enter"` and `submit="tab"` in Codex, or remap `<CR>` in Neovim terminal mode for Claude:**
   - Rejected: making `Tab` steer in Codex traps users with `Tab`-to-queue muscle memory and breaks `SubmitKey::Tab`, and terminal-mode `<CR>` interception breaks Claude interactive dialogs.

## Component Design

### 1. Plugin Configuration (`lua/ava-review/init.lua`)

- Add `agent_queue_messages = true` under the coding-agent options block in `M.defaults` (right after `codex_cmd`), documented with its exact behavior on Claude Code (warm PTY `Ctrl+X Enter` / `chat:queueSubmit`) and Codex (`-c` composer keymap overrides + warm PTY `Tab`, vs. `Enter` when `false`).

### 2. Codex Launch Argv Overrides (`lua/ava-review/agent/command.lua`)

- Add pure constants/helpers:
  - Default Codex queue overrides:
    - `"-c"`, `'tui.keymap.composer.queue=["enter","tab"]'`
    - `"-c"`, `'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]'`
  - `argv_overrides_codex_composer_keymap(argv)`: scans `-c <expr>`, `--config <expr>`, `-c=<expr>`, and `--config=<expr>` tokens (handling whitespace before `=`) and returns `true` if any sets `tui.keymap.composer.queue`, `tui.keymap.composer.submit`, `tui.keymap.composer`, or `tui.keymap`.
  - `append_configured_codex_flags(argv, config)`: when `config.agent_queue_messages ~= false` and `not argv_overrides_codex_composer_keymap(argv)`, appends the two `-c` override pairs to `argv` before any `resume <sessionId>` tokens.
- Keep Claude launch argv unchanged (cold-start `-- <prompt>` runs when no turn is active yet, and Claude has no queueing CLI flag).

### 3. Warm PTY Submit Resolution & Chord Delivery (`lua/ava-review/agent/delivery.lua`, `lua/ava-review/agent/init.lua`)

- Keep `M.profile_to_submit_bytes(profile)` unchanged for pure profile-to-byte compatibility (`"tab"` -> `"\t"`, else `"\r"`).
- Add `M.resolve_submit_bytes(config, profile, kind)` (re-exported on `lua/ava-review/agent/init.lua`):
  - Resolves `should_queue = active_config.agent_queue_messages ~= false` and effective `agent_kind = kind or profile.kind or active_config.agent or "claude"`.
  - When `should_queue` is `false`, returns `"\r"`.
  - When `should_queue` is `true`: `"claude"` returns `"\24\r"`, `"codex"` returns `"\t"`, and any other kind delegates to `M.profile_to_submit_bytes(profile)`.
- Add `M.get_chord_delay_ms(config)` returning `config.agent_chord_delay_ms` when it is a non-negative number, else `50`.
- Update `paste_and_submit` in `lua/ava-review/agent/delivery.lua`:
  - Resolve `submit_bytes = M.resolve_submit_bytes(jpr().config, dispatch.profile, agent_state.kind)`.
  - For 1-byte submit sequences (`"\r"`, `"\t"`), write in one `chansend` call and complete as today.
  - For multi-byte chord sequences (`"\24\r"`), write byte 1 (`"\24"`), wait `get_chord_delay_ms(jpr().config)`, re-check `is_active_target(session, agent_state)`, write the remaining byte (`"\r"`), then scroll, invoke `on_submitted`, and call `finish_dispatch(agent_state)`.

### 4. Tests & Documentation

- **Unit & integration specs:**
  - `tests/lua/agent_command_spec.lua`: verify Codex fresh + resume argv includes the `-c` queue/submit flags by default, omits them when `agent_queue_messages = false`, omits both when `codex_cmd` explicitly sets `-c`/`--config` for `tui.keymap.composer.queue`, `tui.keymap.composer.submit`, `tui.keymap.composer`, or `tui.keymap` (both space-separated and `=` forms), and leaves Claude argv unaffected.
  - `tests/lua/agent_delivery_spec.lua`: verify `resolve_submit_bytes` for Claude/Codex with `agent_queue_messages` unset/`true`/`false`, verify default warm Claude delivery writes paste -> `\24` -> `\r` serialized across back-to-back dispatches, verify exit guard cancels the second chord write if the agent exits mid-chord, and verify `agent_queue_messages = false` writes plain `\r` for both Claude and Codex.
  - `tests/lua/agent_spec/launch_and_send.lua`: update warm Claude capture assertions for default `\24\r`, update fresh/resume Codex argv assertions for default `-c` flags, and cover `agent_queue_messages = false`.
- **Docs:**
  - `README.md`: document `agent_queue_messages = true` in the `opts` snippet (including the Claude Code v2.1.247+ note and manual `~/.claude/keybindings.json` note for Claude).
  - `docs/architecture.md`: update `ava-review` and `ava-review.agent` module table rows.
  - `docs/decisions.md`: update the coding-agent orchestration ADR to record `agent_queue_messages`, Codex `-c` composer keymap overrides, and Claude `\24\r` chorded `chat:queueSubmit` delivery (plus Codex `!` shell-command idle caveat: use `Ctrl+Enter` / `Ctrl+X Ctrl+S` to run `!` shell commands while idle when queueing is on).

## Left to the Builder

- Exact internal helper names and modularization to keep every Lua function `<= 45` lines per repository code style rules.
- Choosing fast chord delays (`agent_chord_delay_ms = 10` or `0`) inside unit tests to keep `just test-lua` snappy.
