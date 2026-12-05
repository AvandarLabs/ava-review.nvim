# Default Agent Message Queueing (`agent_queue_messages`)

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>10</td><td>Insertions (+)</td><td>459</td></tr>
> <tr><td>Added</td><td>0</td><td>Deletions (-)</td><td>44</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+415</td></tr>
> </table>

</small>

## 1. Purpose

While reviewing a pull request in Neovim, a reviewer frequently sends additional local comments with `:AvaReview send` (`gS`), starts a pre-pass review with `:AvaReview prepass`, or types a follow-up directly into the `:AvaReview agent` terminal while the coding agent is already executing a turn. Previously, pressing `Enter` in Codex redirected the agent mid-turn instead of letting it finish its current work (mid-turn steering<sup>G8</sup>), and programmatic prompts sent into an already-running Claude Code terminal ended with plain `Enter` (`\r`), which Claude Code injects between tool calls inside the running turn rather than queueing the prompt to wait its turn. Reviewers had no single Neovim option to make both agents queue follow-ups by default and still opt back into steering when desired.

This change:

- Adds an enabled-by-default `agent_queue_messages` option and launches Codex so `Enter` queues follow-ups unless the user overrides Codex keymaps (§4).
- Submits programmatic follow-up prompts into a running agent terminal using that agent's queue keystroke when enabled, or plain `Enter` when disabled (§5).

## 2. Background technical context

```text
lua/ava-review/
├── init.lua            (changed)
├── session/
└── agent/
    ├── init.lua        (changed)
    ├── command.lua     (changed)
    ├── delivery.lua    (changed)
    └── terminal.lua
crates/
├── review-model/src/
│   └── agent.rs
├── review-core/src/session/
│   └── agent_loop.rs
└── review-rpc/
```

<small>

| Unit | What it is |
| --- | --- |
| `init.lua` | The Neovim plugin entry point that holds default plugin options (`M.defaults`) and merges a user's `setup()` overrides into `ava-review.config`. Every Lua module reads settings such as `agent`, `codex_cmd`, and `agent_queue_messages` from `ava-review.config`. |
| `session/` | Manages one open pull-request or local review per Neovim tab (`session.closing`, `session.agent`, `session.worktree`) and sends JSON-RPC requests to `ava-review serve` through `lua/ava-review/rpc.lua`. It routes `:AvaReview agent`, `:AvaReview send`, `:AvaReview prepass`, and conflict-resolution requests into `agent/init.lua`. |
| `agent/init.lua` | Coordinates a review tab's `:AvaReview agent` terminal for `:AvaReview agent`, `:AvaReview send`, `:AvaReview prepass`, and conflict resolution, and re-exports helpers from `command.lua`, `delivery.lua` (including `get_submit_bytes_from_config`), and `terminal.lua`. It requests launch plans<sup>G7</sup> (using an explicit `:AvaReview agent <kind>` argument or `ava-review.config.agent`) and prompt dispatches<sup>G5</sup> (using `ava-review.config.agent`) from the Rust engine, and sends `confirmSend` after delivery finishes. |
| `agent/command.lua` | Command-line builder that parses `claude_cmd` or `codex_cmd` from `ava-review.config` and builds the CLI argument list to launch or resume Claude Code or Codex from an engine launch plan<sup>G7</sup>. Called by `agent/init.lua` before `agent/terminal.lua` spawns the process. |
| `agent/delivery.lua` | Queues and writes programmatic prompts into a running agent terminal using bracketed paste<sup>G1</sup> and a trailing submit keystroke via Neovim's `chansend`. Called by `agent/init.lua`, it serializes prompts through `agent_state.pending_dispatches` and `agent_state.is_delivering` before invoking `on_submitted` (the callback `agent/init.lua` uses to send `confirmSend` to the Rust engine). |
| `agent/terminal.lua` | Spawns and tracks the Neovim `:terminal` process for a review tab's coding agent and creates `session.agent` (the `agent_state` table holding the running CLI's `kind`, job ID, `exited` flag, and dispatch<sup>G5</sup> queue). `agent/delivery.lua` checks its `has_live_agent` helper before every terminal write. |
| `review-model/src/agent.rs` | Defines the Rust engine's agent data types, including `AgentLaunchPlan`, `AgentDispatch`, and `AgentProfile` (the engine's default `submitKey` and `submitDelayMs` for Claude Code or Codex). `agent_loop.rs` populates these types and `review-rpc/` returns them to Neovim over JSON-RPC. |
| `agent_loop.rs` | Implements `prepare_agent_launch`, `prepare_send`, `prepare_prepass`, `prepare_conflict_resolution`, and `confirm_send` on the Rust `ReviewSession`. It formats review prompts, attaches an `AgentProfile` for the agent kind Neovim requested, and records confirmed dispatch<sup>G5</sup> rounds on disk. |
| `review-rpc/` | The JSON-RPC server (`ava-review serve`) that routes agent requests such as `prepareSend` and `confirmSend` to `agent_loop.rs`. It reports `PROTOCOL_VERSION` during the startup handshake, which `session/` checks against `lua/ava-review/rpc.lua`. |

</small>

## 3. Shape of the solution

This section traces how one Neovim setting flows into the two places this change acts: building the command that launches the agent process (§4) and choosing the submit keystroke when sending prompts into an already-running agent terminal (§5).

A single boolean option, `agent_queue_messages` (default `true` in `lua/ava-review/init.lua`), controls both paths without altering the Rust review engine or the JSON-RPC protocol (`PROTOCOL_VERSION` stays unchanged). When `ava-review.nvim` launches an agent terminal (through `:AvaReview agent` or a cold-start send), `lua/ava-review/agent/command.lua` checks `ava-review.config.agent_queue_messages` to decide whether to pass `-c` configuration flags that rebind Codex's prompt-input (composer<sup>G4</sup>) keys before any `resume` subcommand. When `ava-review.nvim` sends a prompt (`:AvaReview send`, `:AvaReview prepass`, or conflict resolution) over the agent terminal PTY (an already-running terminal, a cold-start Codex launch, or an oversized Claude prompt: a warm dispatch<sup>G10</sup>), `lua/ava-review/agent/delivery.lua` checks `ava-review.config.agent_queue_messages` and the running terminal's `agent_state.kind` to choose the trailing submit keystroke and decide whether to write one byte or send Claude Code's two-key `Ctrl+X Enter` chord<sup>G2</sup> across two writes. The two paths execute separately, sharing one constraint for Codex: §4 keeps `Tab` bound to queueing so §5's `Tab` submit byte continues to work.

```mermaid
%%{init: {'themeVariables': {'fontSize': '18px'}, 'flowchart': {'wrappingWidth': 300, 'nodeSpacing': 36, 'rankSpacing': 48}}}%%
flowchart TD
    Cfg["Neovim setup:<br/>jpr.config.agent_queue_messages<br/>(default true)"]
    Launch["Agent launch:<br/>command.create_launch_argv_from_plan"]
    Warm["Running-terminal send:<br/>delivery.write_submit_and_finish"]

    Cfg -->|"checked at launch"| Launch
    Cfg -->|"checked at submit"| Warm

    Launch -->|"Codex + enabled +<br/>no codex_cmd keymap"| CodexFlags["Append -c composer.queue<br/>and -c composer.submit<br/>before resume"]
    Launch -->|"Claude or disabled or<br/>codex_cmd override"| PlainLaunch["Keep user launch argv<br/>without keymap flags"]

    CodexFlags ~~~ Warm
    PlainLaunch ~~~ Warm

    Warm -->|"enabled +<br/>running Claude"| ClaudeChord["Write Ctrl+X, pause 50 ms,<br/>verify active target,<br/>write Enter"]
    Warm -->|"enabled +<br/>running Codex"| CodexTab["Write Tab byte"]
    Warm -->|"disabled (false)"| SteerEnter["Write Enter byte"]
```

> *One Lua setting drives both paths: Codex receives CLI keymap flags at launch when not overridden by `codex_cmd`, while prompts sent into a running terminal pick their submit keystroke from `ava-review.config.agent_queue_messages` and the running terminal's `agent_state.kind`.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **`-c composer.queue` / `composer.submit`** | Shorthand for Codex CLI config overrides `-c tui.keymap.composer.queue=...` and `-c tui.keymap.composer.submit=...`, controlling which keys queue versus immediately submit in Codex's prompt input box. |
> | **`codex_cmd`** | Neovim config option (`ava-review.config.codex_cmd`) supplying the Codex CLI executable and any user-configured flags. |
> | **`resume`** | Codex subcommand (`codex [OPTIONS] resume <SESSION_ID>`) used when reattaching to an existing session. |
> | **active target** | Check that the review tab is not closing and the same live agent process is still attached to the session. |

## 4. Launching Codex CLI passes prompt-queueing keymap flags unless `codex_cmd` already sets prompt-input keymaps

This strand covers how `lua/ava-review/agent/command.lua` makes manual `Enter` presses queue inside Codex terminals by default while staying compatible with existing `Tab` queueing, `codex resume`, and explicit user `codex_cmd` overrides.

### 4.1 The command builder appends both Codex queue and submit keymap flags before `resume` to avoid a startup key conflict

Codex CLI permanently enables mid-turn steering<sup>G8</sup> (its older `features.steer` config toggle was removed, so steering cannot be disabled with a feature flag) and validates the keymap of its prompt input box (which Codex calls the composer<sup>G4</sup>) at startup. Because Codex defaults `tui.keymap.composer.submit` to `"enter"` and checks `composer.submit` and `composer.queue` for collisions in the same validation pass, overriding only `tui.keymap.composer.queue="enter"` causes Codex to exit immediately with an ambiguous-binding error.

To avoid that crash and keep `Tab` queueing intact, `lua/ava-review/agent/command.lua` defines both flags together in `CODEX_QUEUE_KEYMAP_ARGS`:

- `-c 'tui.keymap.composer.queue=["enter","tab"]'` makes both manual `Enter` and manual `Tab` queue follow-up messages while a turn is running (and submit normally when idle, except `!`-prefixed shell commands; see §7), keeping Codex users' `Tab` muscle memory and `ava-review.nvim`'s programmatic `Tab` (`\t`) submits into a running Codex terminal (§5) working unchanged.
- `-c 'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]'` moves immediate mid-turn steering<sup>G8</sup> onto the same shortcuts Claude Code uses for its immediate-send action (`chat:sendNow`: `Ctrl+Enter` on terminals with extended keys<sup>G6</sup>, `Ctrl+X Ctrl+S` everywhere).

`create_launch_argv_from_plan` calls `append_configured_codex_flags(argv, active_config)` before appending `{ "resume", plan.sessionId }` when resuming a prior session (`plan.isResume == true` with a non-empty `plan.sessionId`). That ordering places both `-c` pairs in the top-level `[OPTIONS]` slot of `codex [OPTIONS] resume <SESSION_ID>` rather than after the `resume` subcommand. Passing `agent_queue_messages = false` skips both flags so Codex reads `~/.codex/config.toml` and built-in defaults unchanged.

### 4.2 Before adding defaults, the command builder scans `codex_cmd` for five Codex config-flag spellings across four keymap keys and skips both default flags on any match

When a user configures custom prompt-input (composer<sup>G4</sup>) keymaps directly in `codex_cmd`, injecting either plugin default could overwrite their preference or trigger Codex's ambiguous-binding startup failure. `argv_overrides_codex_composer_keymap` therefore scans `argv` for any explicit composer keymap setting and suppresses both injected `-c` pairs when one is found.

**File: `lua/ava-review/agent/command.lua`**

```lua {6-7,9-10,12-13,18-20}
local function argv_overrides_codex_composer_keymap(argv)
    local index = 1
    while index <= #argv do
        local token = argv[index]
        local expression = nil
        if token == "-c" or token == "--config" then
            expression = argv[index + 1]
            index = index + 2
        elseif token:sub(1, 2) == "-c" and #token > 2 then
            expression = token:sub(3, 3) == "=" and token:sub(4) or token:sub(3)
            index = index + 1
        elseif token:sub(1, 9) == "--config=" then
            expression = token:sub(10)
            index = index + 1
        else
            index = index + 1
        end
        local config_key = extract_codex_config_key(expression)
        if config_key and CODEX_COMPOSER_KEYMAP_KEYS[config_key] then
            return true
        end
    end
    return false
end
```

The scanner recognizes all five flag spellings accepted by Codex's Rust `clap` CLI parser: `-c <expr>`, `--config <expr>`, `-c=<expr>`, attached `-c<expr>`, and `--config=<expr>`. `extract_codex_config_key` takes the substring before the first `=` and trims surrounding whitespace, then checks `CODEX_COMPOSER_KEYMAP_KEYS`: the two leaf keys (`tui.keymap.composer.queue`, `tui.keymap.composer.submit`) and their two parent TOML tables (`tui.keymap`, `tui.keymap.composer`), since setting a parent table can also override `queue` or `submit`.

Worked boundary inputs:

| `codex_cmd` input | Extracted `config_key` and action | Resulting new-session argv |
| --- | --- | --- |
| `"codex -c model=\"o3\""` | `"model"` (inject both defaults) | `codex`, `-c`, `model=o3`, `-c`, `tui.keymap.composer.queue=...`, `-c`, `tui.keymap.composer.submit=...` |
| `"codex -ctui.keymap.composer.queue=tab"` | `"tui.keymap.composer.queue"` (skip both) | `codex`, `-ctui.keymap.composer.queue=tab` |
| `{ "codex", "-c", 'tui.keymap.composer.queue = ["tab"]' }` | `"tui.keymap.composer.queue"` (skip both) | `codex`, `-c`, `tui.keymap.composer.queue = ["tab"]` |
| `{ "codex", "--config", "tui.keymap.composer={}" }` | `"tui.keymap.composer"` (skip both) | `codex`, `--config`, `tui.keymap.composer={}` |

Because `parse_command_argv` always constructs a fresh Lua list from `codex_cmd`, appending `-c` flags and `resume` never mutates a table the caller passed to `setup()`.

## 5. Prompts sent into a running agent terminal use that agent's queue-submit keystroke

This strand connects to §4 by governing warm dispatches<sup>G10</sup> that `ava-review.nvim` sends programmatically (`:AvaReview send`, `:AvaReview prepass`, and conflict resolution) into an already-running agent terminal, including Claude Code where no CLI flag exists to configure queueing.

### 5.1 Submit-key selection checks which agent is running in the terminal before the agent profile returned by the Rust engine

Before writing the trailing submit keystroke for a prompt, `lua/ava-review/agent/delivery.lua` must decide which agent is actually receiving the bytes. It replaces direct calls to `profile_to_submit_bytes(dispatch.profile)` with `get_submit_bytes_from_config(active_config, dispatch.profile, agent_state.kind)` (also re-exported on `lua/ava-review/agent/init.lua`), while keeping `profile_to_submit_bytes` exported and using it as the fallback for unrecognized agent kinds.

**File: `lua/ava-review/agent/delivery.lua`**

```lua {2-4,13-15}
local function get_agent_kind_from_config(active_config, profile, kind)
    if type(kind) == "string" and kind ~= "" then
        return kind
    end
    if type(profile) == "table" and type(profile.kind) == "string" and profile.kind ~= "" then
        return profile.kind
    end
    return active_config.agent
end
...
function M.get_submit_bytes_from_config(config, profile, kind)
    local active_config = type(config) == "table" and config or jpr().config
    if active_config.agent_queue_messages == false then
        return "\r"
    end
    local effective_kind = get_agent_kind_from_config(active_config, profile, kind)
    if effective_kind == "claude" then
        return CLAUDE_QUEUE_SUBMIT_BYTES
    end
    if effective_kind == "codex" then
        return "\t"
    end
    return M.profile_to_submit_bytes(profile)
end
```

The highlighted `agent_queue_messages == false` guard treats omitted (`nil`) and `true` values identically as enabled, returning `"\r"` only when `agent_queue_messages` is explicitly `false`. When queueing is enabled, the highlighted check in `get_agent_kind_from_config` prefers `kind` (`agent_state.kind`, the process actually running in the terminal) before falling back to `profile.kind` and `active_config.agent`.

That precedence closes a cross-agent failure mode. `M.send`, `M.prepass`, and `M.resolve_conflicts` in `lua/ava-review/agent/init.lua` request prompts using `jpr().config.agent`, not `session.agent.kind` (left unchanged as out-of-scope preexisting RPC wiring; see §7). If a reviewer sets `agent = "codex"` in their Neovim config and opens Claude explicitly with `:AvaReview agent claude`, `prepareSend` returns `dispatch.profile = { kind = "codex", submitKey = "tab" }` while `agent_state.kind` is `"claude"`. Checking `agent_state.kind` first returns `CLAUDE_QUEUE_SUBMIT_BYTES` (`"\24\r"`, where Lua decimal escape `\24` is ASCII `0x18` / `Ctrl+X` and `\r` is `Enter`) rather than `"\t"`, which does not submit a prompt in Claude Code.

| `agent_queue_messages` | Live `agent_state.kind` | `dispatch.profile.submitKey` | Returned submit bytes | Agent behavior |
| --- | --- | --- | --- | --- |
| `true` or `nil` | `"claude"` | `"enter"` or `"tab"` | `"\24\r"` (`Ctrl+X Enter`) | Claude `chat:queueSubmit` (v2.1.247+) |
| `true` or `nil` | `"codex"` | `"tab"` or `"enter"` | `"\t"` (`Tab`) | Codex `composer.queue` |
| `false` | `"claude"` or `"codex"` | any | `"\r"` (`Enter`) | Standard / mid-turn steering<sup>G8</sup> submit |

### 5.2 Claude Code's `Ctrl+X Enter` queue submit sends the two keys 50 ms apart while checking the terminal stays active and holding the delivery lock

When delivering a prompt into a running terminal, `paste_and_submit` first writes the bracketed paste<sup>G1</sup> text and waits on an existing paste-to-submit settle timer<sup>G9</sup> (`get_submit_delay_ms`: at least `350` ms for Claude Code, `200` ms for Codex) so the agent TUI finishes ingesting the pasted text before `write_submit_and_finish` sends the submit keystroke. Claude Code's `chat:queueSubmit` action is a two-key chord<sup>G2</sup> (`Ctrl+X` then `Enter`), and writing `"\24\r"` in one `chansend` chunk risks a same-tick race where the TUI reads `\r` before entering its chord-wait state<sup>G3</sup> and treats `\r` as a plain steering<sup>G8</sup> `Enter`. `write_submit_and_finish` therefore branches on `#submit_bytes`: single-byte submits (`"\r"`, `"\t"`) write once and finish immediately, while multi-byte chords write the first byte (`"\24"`), wait `get_chord_delay_ms(active_config)` (default `50` ms, with an optional internal `agent_chord_delay_ms` override on `ava-review.config` used by tests like `agent_submit_delay_ms`, not in `M.defaults`), re-check `is_active_target(session, agent_state)`, and only then write the trailing `"\r"` and fire `on_submitted`.

```mermaid
%%{init: {'flowchart': {'nodeSpacing': 55, 'rankSpacing': 55}}}%%
stateDiagram-v2
    [*] --> Delivering: drain_next_dispatch sets<br/>is_delivering = true
    Delivering --> Settling: bracketed paste written
    Delivering --> Released: paste chansend fails<br/>or target inactive
    Settling --> SingleSubmit: settle timer fires,<br/>1-byte submit (\r or \t)
    Settling --> ChordWait: settle timer fires,<br/>\24 written
    Settling --> Released: target inactive or<br/>\24 write fails
    SingleSubmit --> Released: submit chansend fails
    SingleSubmit --> Confirmed: submit chansend<br/>succeeds
    ChordWait --> Released: target inactive or<br/>\r write fails
    ChordWait --> Confirmed: chord timer fires,<br/>active target, \r written
    Confirmed --> Released: scroll terminal to bottom,<br/>confirmSend, release lock
    Released --> [*]: is_delivering = false and<br/>drain next queued dispatch
```

> *`agent_state.is_delivering` stays `true` across both the post-paste settle timer<sup>G9</sup> and the 50 ms chord<sup>G2</sup> timer, so a second dispatch<sup>G5</sup> arriving mid-chord waits in `pending_dispatches` until after the trailing `\r` finishes, and a mid-chord exit or close skips `\r` and `confirmSend` while still releasing the lock.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **settle timer<sup>G9</sup>** | Post-paste wait (`get_submit_delay_ms`: 350 ms+ for Claude, 200 ms for Codex) so the agent TUI finishes ingesting pasted text. |
> | **chord<sup>G2</sup> timer** | 50 ms wait (`get_chord_delay_ms`) between `Ctrl+X` (`\24`) and `Enter` (`\r`) for Claude Code's `chat:queueSubmit`. |
> | **`chansend`** | Neovim function (`vim.fn.chansend`) that writes raw bytes to the running agent terminal PTY. |
> | **`is_delivering`** | Per-terminal lock on `agent_state` set by `drain_next_dispatch` so only one prompt writes at a time. |
> | **target inactive** | `is_active_target` returns `false` because the review tab is closing, the agent exited, or `session.agent` changed. |
> | **`confirmSend`** | JSON-RPC call invoked via `on_submitted` to record the sent prompt round in the Rust engine. |

If `agent_state.exited` flips `true`, `session.closing` becomes `true`, or `session.agent` changes during the 50 ms chord<sup>G2</sup> pause, `is_active_target` returns `false`, `write_submit_and_finish` skips writing `"\r"` and skips `confirmSend`, and `finish_dispatch` clears `is_delivering` so no stale lock remains.

## 6. Decisions

- **When launching Codex with queueing enabled, `ava-review.nvim` passes `-c` flags that bind both `Enter` and `Tab` to queue (`tui.keymap.composer.queue=["enter","tab"]`) and move immediate submit to `Ctrl+Enter` / `Ctrl+X Ctrl+S` (`tui.keymap.composer.submit`), rather than swapping `queue="enter"` and `submit="tab"`.** Rebinding `Tab` to `submit` would make existing Codex users' `Tab`-to-queue muscle memory steer unexpectedly and would break `ava-review.nvim`'s programmatic `Tab` (`\t`) delivery into running Codex terminals. Keeping `Tab` in `queue` preserves both while aligning immediate mid-turn steering<sup>G8</sup> shortcuts with Claude Code's `chat:sendNow`; reverse this if Codex users prefer `Tab` for immediate steering and for running `!`-prefixed shell commands while idle.
- **When `codex_cmd` already sets `tui.keymap`, `tui.keymap.composer`, `tui.keymap.composer.queue`, or `tui.keymap.composer.submit`, `ava-review.nvim` skips injecting both default Codex `-c` flags rather than skipping only the matching key.** Codex rejects launches where `composer.queue` and `composer.submit` collide, so injecting only the other half would crash startup when a user overrides one key. Reverse this only if Codex stops validating `composer.queue` and `composer.submit` together.
- **When sending a queued prompt into a running Claude Code terminal, `ava-review.nvim` writes `Ctrl+X` (`"\24"`) and `Enter` (`"\r"`) as two terminal writes (`chansend`) separated by `50` ms rather than one two-byte write.** Splitting the chord<sup>G2</sup> prevents same-tick chord-wait state<sup>G3</sup> races while writing the identical byte stream to the PTY and keeping the terminal's `is_delivering` lock held throughout. Reverse this if Claude Code exposes a non-chord queue mechanism or structured submission channel for live interactive sessions.
- **`ava-review.nvim` does not pass a CLI flag, wrap `CLAUDE_CONFIG_DIR`, or remap `<CR>` in Neovim terminal mode to make manually typed `Enter` presses queue inside Claude Code.** Checked as of Claude Code v2.1.330, Claude Code has no CLI flag, `--settings` key, or environment variable for queueing or keybindings; isolating `CLAUDE_CONFIG_DIR` would isolate auth, settings, transcripts (`--resume` / `--session-id`), plugins, and MCP servers, and remapping `<CR>` in Neovim terminal mode would break Claude permission prompts, `/model` pickers, and the task and agent status rows below the prompt. Reverse this if Anthropic adds a CLI flag or `--settings` key for queueing.
- **`agent_queue_messages` lives exclusively in Lua configuration without modifying the Rust engine's `AgentProfile` type or bumping the JSON-RPC `PROTOCOL_VERSION`.** Existing agent launch and timing overrides (`claude_model`, `claude_effort`, `agent_submit_delay_ms`) already live in Lua `ava-review.config`, so keeping queueing there avoids a binary protocol migration. Reverse this if another frontend needs engine-managed queueing preferences.

## 7. Deliberately not handled

- **Manual `Enter` queueing inside Claude Code:** Reviewers who also want manually typed `Enter` presses inside Claude Code to use `chat:queueSubmit` must bind `"enter": "chat:queueSubmit"` under the `"Chat"` context in `~/.claude/keybindings.json`.
- **Submitting `!`-prefixed shell commands with `Enter` while idle in Codex:** Codex runs a local shell command when an idle prompt starts with `!`, and its composer<sup>G4</sup> intentionally prevents `composer.queue` from submitting those commands. With `agent_queue_messages = true`, users submit idle `!` commands with `Ctrl+Enter` or `Ctrl+X Ctrl+S`, or set `agent_queue_messages = false`.
- **Broader parent-table or TOML-quoted Codex keymap overrides (`-c tui={...}` or quoted key paths):** Only the exact unquoted dotted keys `tui.keymap`, `tui.keymap.composer`, `tui.keymap.composer.queue`, and `tui.keymap.composer.submit` trigger automatic override suppression; users setting composer<sup>G4</sup> keymaps inside a broader `-c tui=...` table or with quoted TOML key paths can set `agent_queue_messages = false`.
- **Claude Code versions older than v2.1.247 or unbound `ctrl+x enter`:** `chat:queueSubmit` requires Claude Code v2.1.247+ with its default `ctrl+x enter` binding intact. An unrecognized `Ctrl+X Enter` chord<sup>G2</sup> may leave the pasted prompt unsubmitted in the input box, so users on older versions or custom keybindings can set `agent_queue_messages = false`.
- **Passing the live terminal's `session.agent.kind` in `prepareSend` / `preparePrepass` / `prepareConflictResolution` RPCs:** `lua/ava-review/agent/init.lua` continues sending `ava-review.config.agent` on those RPCs (preexisting behavior); §5.1 ensures warm dispatches<sup>G10</sup> still write the live terminal's submit bytes.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Run each focused Lua unit and integration spec from the repository root:

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/agent_command_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/agent_delivery_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua
   ```

   Confirm each command exits `0` and prints `<spec>: ok`.

2. Run the full workspace check suite (`cargo fmt`, `cargo clippy`, Rust workspace tests, and every Lua spec):

   ```sh
   just check
   ```

3. Open Neovim in a review repository with default `require("ava-review").setup({})` (`agent_queue_messages = true`), start a review with `:AvaReview open` or `:AvaReview local`, and open Claude Code with `:AvaReview agent claude`. Start a multi-step prompt so Claude is actively working, add a local comment (`gc`, pressing `<C-g>` in the compose float to switch from GitHub draft to local if reviewing a PR via `:AvaReview open`), and send it with `gS` (confirming the modal).
   - **Before this change:** Warm dispatches<sup>G10</sup> to Claude ended with plain `\r` (`chat:submit`), delivering between tool calls inside the active turn.
   - **Now:** Warm dispatches<sup>G10</sup> to Claude send `\24` followed 50 ms later by `\r` (`Ctrl+X Enter`, `chat:queueSubmit` on Claude Code v2.1.247+), queueing the comment for after the active turn.

4. Exit the running Claude Code process inside its terminal (for example `/exit` or `Ctrl+D`, or close and reopen the review with `:AvaReview close`) so the tab has no live agent, then open Codex with `:AvaReview agent codex` under default setup (`agent_queue_messages = true`). Confirm Codex boots without keymap conflict errors, start a turn, type a follow-up prompt in the terminal, and press `Enter`.
   - **Before this change:** Pressing `Enter` while Codex worked steered the running turn immediately unless you remembered to press `Tab`.
   - **Now:** Pressing `Enter` (or `Tab`) queues the follow-up while Codex works and submits normally when idle; `Ctrl+Enter` or `Ctrl+X Ctrl+S` steers mid-turn.

5. Opt out by configuring `require("ava-review").setup({ agent_queue_messages = false })`, exit the running Codex process inside its terminal (closing the split window alone hides the live terminal rather than respawning it) or reopen the review, and run `:AvaReview agent codex`. Confirm Codex launches without `-c tui.keymap.composer.queue` / `tui.keymap.composer.submit` flags (manual `Enter` steers mid-turn again) and that a new warm dispatch<sup>G10</sup> (add a local comment and press `gS`, or run `:AvaReview prepass`) ends with plain `\r`.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Bracketed paste | Terminal escape framing (`\27[200~` ... `\27[201~`, with raw `ESC` bytes stripped) that tells a terminal program to accept pasted text (including newlines) as literal input rather than pressing `Enter`. `ava-review.nvim` wraps every prompt sent to a running agent terminal in bracketed paste before sending the submit keystroke. |
| **G2** Chord | A multi-key terminal shortcut sent as sequential keystrokes rather than a single byte, specifically Claude Code's `Ctrl+X` followed by `Enter` (`"\24\r"`). `ava-review.nvim` sends the two bytes separately with a 50 ms pause so Claude Code enters its chord-wait state<sup>G3</sup> before reading `Enter`. |
| **G3** Chord-wait state | The temporary input state a terminal program enters after reading the prefix key of a chord<sup>G2</sup> (here `Ctrl+X`), during which the next key (`Enter`) completes the chord instead of acting as a standalone keypress. |
| **G4** Composer | Codex CLI's prompt input area, whose key bindings live under `tui.keymap.composer.*` (including `composer.queue` and `composer.submit`). Overriding these keys with `-c` flags controls whether pressing `Enter` or `Tab` queues a follow-up prompt or submits it immediately. |
| **G5** Dispatch | A formatted prompt payload (`AgentDispatch` in Rust) that the engine prepares for `:AvaReview send`, `:AvaReview prepass`, or conflict resolution so Neovim can deliver it to the agent terminal. Each confirmed send is recorded on disk as a numbered dispatch round. |
| **G6** Extended keys | Terminal keyboard protocols (such as the kitty keyboard protocol or CSI-u) that transmit modified keys like `Ctrl+Enter` distinctly from plain `Enter`. On terminals without extended-key reporting, `Ctrl+X Ctrl+S` provides a portable fallback for immediate submit. |
| **G7** Launch plan | Startup instructions (`AgentLaunchPlan` in Rust) that the Rust engine returns before Neovim opens an agent terminal, specifying which agent CLI to run (`claude` or `codex`), the persisted session ID, whether to resume a prior session, and the engine socket path. |
| **G8** Mid-turn steering (steering) | Submitting a follow-up prompt while a coding agent is already executing a turn so the agent injects it between tool calls and redirects its current work, rather than letting the current turn finish first. |
| **G9** Settle timer | The delay (`get_submit_delay_ms`, defaulting to at least 350 ms for Claude Code and 200 ms for Codex) that `ava-review.nvim` waits after writing a bracketed paste<sup>G1</sup> before sending the submit keystroke, giving the agent TUI time to ingest the pasted text. |
| **G10** Warm dispatch (warm PTY) | A prompt that `ava-review.nvim` pastes and submits over the agent terminal's pseudo-terminal (PTY), used for already-running terminals, cold-start Codex launches, and oversized Claude prompts over 32,768 bytes, as opposed to a cold-start prompt passed as a CLI argument when first launching Claude Code. |

</small>
