# Standalone Coding-Agent Panel and Visual Code-Range Insertion

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>32</td><td>Insertions (+)</td><td>1,669</td></tr>
> <tr><td>Added</td><td>9</td><td>Deletions (-)</td><td>245</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+1,424</td></tr>
> </table>

</small>

## 1. Purpose

Previously, pressing `<leader>A` or running `:AvaReview agent` only worked inside an active pull-request or local review tab because the shortcut was bound only on review buffers and launching an agent required a running review session<sup>G10</sup>. Engineers editing ordinary files outside a review could not open a coding agent split with the same shortcut and settings, and reviewers inside or outside a review had no built-in way to highlight lines in Visual mode and paste a `file:line` reference into the agent prompt without submitting it.

This change:

- Lets users open an isolated per-tab standalone coding-agent panel in any non-review Neovim tab without starting the review engine<sup>G9</sup> (§4).
- Pastes `file:line` Markdown links from Visual selections or Ex line ranges into the agent prompt without submitting (§5).
- Binds `<leader>A` globally in Normal and Visual modes and exposes **Coding Agent Panel** in the Command Palette<sup>G5</sup> outside review sessions<sup>G10</sup> (§6).

## 2. Background technical context

```text
plugin/
└── ava-review.lua         (changed)
lua/ava-review/
├── keymaps.lua            (changed)
├── commands/
│   ├── dispatch.lua       (changed)
│   └── schema/            (changed)
├── tui/
│   └── context.lua        (changed)
├── session/
│   ├── init.lua
│   └── commands.lua       (changed)
├── agent/
│   ├── init.lua           (changed)
│   ├── dispatch.lua       (new)
│   ├── standalone.lua     (new)
│   ├── reference.lua      (new)
│   ├── terminal.lua       (changed)
│   └── delivery.lua       (changed)
└── views/
    └── layout.lua
```

<small>

| Unit | What it is |
| --- | --- |
| `plugin/ava-review.lua` | Neovim startup script that registers `:AvaReview`, `<Plug>(ava-review-*)` mappings, and default global shortcuts such as `<leader>a` and `<leader>A`. Forwards triggered actions into `commands/dispatch.lua`. |
| `keymaps.lua` | Binds global shortcuts on `setup()` and buffer-local shortcuts inside review tabs. Replaces or deletes only plugin-owned global mappings when keys are remapped or disabled. |
| `commands/dispatch.lua` | Routes `:AvaReview` Ex subcommands and `<Plug>` actions to `session/commands.lua`, capturing the Visual selection or Ex line range when `agent` runs. |
| `commands/schema/` | Declares every Command Palette<sup>G5</sup> entry, its interactive stepper<sup>G12</sup> prompts, and the visibility predicates in `predicates.lua` that filter available commands. |
| `tui/context.lua` | Snapshots the current tab's review session<sup>G10</sup>, read-only status, cursor buffer, and coding-agent state for `commands/schema/` when the Command Palette<sup>G5</sup> opens. |
| `session/init.lua` | Tracks open pull-request and local review tabs in `by_tab`, keyed by tabpage handle. Review commands, the statusline, and `<C-w>=` read `current()` to test whether the tab is a review. |
| `session/commands.lua` | Attaches user-facing `:AvaReview` handlers (`agent_current`, `send_current`, `sync_current`) onto `session/init.lua`. Forwards `agent_current` to `agent.toggle_or_insert` without requiring an open review session<sup>G10</sup>. |
| `agent/init.lua` | Entry point for opening, hiding, and sending prompts to Claude or Codex. Resolves review session<sup>G10</sup> vs standalone host<sup>G11</sup> and delegates review-only dispatches to `agent/dispatch.lua`. |
| `agent/dispatch.lua` | Extracted review-only prompt delivery helpers (`send`, `prep`, `prepass`, `resolve_conflicts`, confirmation modal, and float completion notices), kept separate from standalone tabs. |
| `agent/standalone.lua` | Tracks one standalone host<sup>G11</sup> per non-review tab in its own `by_tab` table outside `session/init.lua`, strips `AVA_REVIEW_*` env vars, and stops background jobs on tab or editor exit. |
| `agent/reference.lua` | Captures Visual selections or Ex line ranges and formats real files, base diff splits<sup>G1</sup>, and diff stream<sup>G6</sup> selections as Markdown `file:line` links. |
| `agent/terminal.lua` | Spawns, shows, hides, and closes the Neovim `:terminal` running the agent CLI (using `agent/window.lua` for sizing and window placement) and binds terminal shortcuts. |
| `agent/delivery.lua` | Queues text for a running agent terminal in FIFO order and writes bracketed paste<sup>G2</sup> once the CLI signals paste readiness, supporting both submitted dispatches and non-submitting inserts. |
| `views/layout.lua` | Reconciles configured widths for the diff sidebar and vertical coding-agent split when windows open or close. Attached to every review session<sup>G10</sup> and standalone host<sup>G11</sup>. |

</small>

## 3. Shape of the solution

This section gives the end-to-end architecture across all three strands before each strand examines its own rules and edge cases. The three strands build directly on one another: Strand 1 introduces a per-tab standalone host<sup>G11</sup> that launches the agent CLI directly instead of asking the review engine<sup>G9</sup> over RPC; Strand 2 layers visual and Ex-range Markdown link formatting and non-submitting terminal pasting onto both standalone and review agents; Strand 3 wires global Normal/Visual `<leader>A` keymaps, ranged `:AvaReview agent` command routing, and Command Palette<sup>G5</sup> visibility into those entry points.

```mermaid
%%{init: {'flowchart': {'nodeSpacing': 55, 'rankSpacing': 55}}}%%
flowchart TD
    Entry["User runs &lt;leader&gt;A in<br/>Normal/Visual,<br/>:[range]AvaReview agent,<br/>or Command Palette"]
    Dispatch["commands/dispatch.lua<br/>captures raw Visual<br/>selection or Ex range"]
    SessionCmd["session/commands.lua<br/>forwards to<br/>agent.toggle_or_insert"]
    Target["agent/init.lua resolves<br/>existing review session<br/>or standalone host"]
    Ref["agent/reference.lua builds<br/>Markdown file:line link<br/>from file, base diff split,<br/>or diff stream"]
    Standalone["agent/standalone.lua<br/>manages per-tab host,<br/>layout attach, clean env,<br/>and tab/exit cleanup"]
    ReviewRPC["Review session calls<br/>prepareAgentLaunch RPC<br/>and review env builder"]
    Terminal["agent/terminal.lua spawns<br/>or shows Neovim :terminal<br/>and binds buffer keys"]
    Delivery["agent/delivery.lua queues<br/>bracketed paste<br/>in FIFO order<br/>(submit=false for inserts,<br/>submit=true for dispatches)"]

    Entry --> Dispatch
    Dispatch --> SessionCmd
    SessionCmd --> Target
    Target -->|"when selection<br/>is present"| Ref
    Ref -->|"valid link"| Target
    Target -->|"no review session<br/>in tab"| Standalone
    Target -->|"active review session<br/>in tab"| ReviewRPC
    Standalone -->|"direct CLI argv<br/>+ clear_env"| Terminal
    ReviewRPC -->|"launch plan +<br/>AVA_REVIEW_* env"| Terminal
    Terminal -->|"live agent_state"| Delivery
```

> *All three entry points converge on `agent.toggle_or_insert`, which keeps non-review tabs out of `session.by_tab` while sharing terminal lifecycle management and the paste-readiness delivery queue with review sessions<sup>G10</sup>.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **clear_env** | Option on `vim.fn.jobstart` that prevents inheriting Neovim's parent environment so ambient `AVA_REVIEW_*` variables cannot leak. |
> | **launch plan** | Payload returned by the review engine's<sup>G9</sup> `prepareAgentLaunch` RPC carrying agent kind, session ID, resume flag, and daemon socket. |
> | **agent_state** | Runtime table holding the coding-agent terminal buffer, window, job ID, readiness flag, and pending paste queue. |

## 4. Non-review tabs track standalone coding-agent panels separately from review sessions while sharing terminal launch and split sizing

This section covers the first strand: how a non-review tab owns a coding-agent panel without touching `ava-review.session.by_tab`, how direct CLI launch differs from review-engine launch, why review-only prompt dispatch helpers moved into their own module, and how terminal teardown avoids a Neovim 0.11 `term_delayed_free` hang.

### 4.1 Non-review tabs store standalone agent state in `agent/standalone.lua` rather than the review session table (`session.by_tab`) so review features ignore them

To let non-review tabs run a coding agent without activating review UI or commands, `lua/ava-review/agent/standalone.lua` maintains a separate per-tab lookup table `M.by_tab` keyed by Neovim tabpage handle. Each entry is a lightweight standalone host<sup>G11</sup> table `{ tab, worktree, is_standalone = true, agent = nil }` that duck-types only the fields read by `agent/init.lua`, `agent/terminal.lua`, `agent/window.lua`, `agent/delivery.lua`, and `views/layout.lua`; its `worktree` field holds the tab's current working directory (`vim.fn.getcwd()`) because `agent/terminal.lua` passes `session.worktree` as the spawned process's working directory. Keeping standalone hosts out of `ava-review.session.by_tab` guarantees that `session.current()` remains `nil` in non-review tabs, so `ava_review.statusline()`, review-only commands (`:AvaReview sync`, `:AvaReview close`, `gP`), `<C-w>=` review layout reset, and automatic `:tabnew` review-tab duplication never treat a standalone tab as a pull-request review.

**File: `lua/ava-review/agent/standalone.lua`**

```lua {7-15}
function M.get_or_create_for_tab(tab)
    local target_tab = tab or vim.api.nvim_get_current_tabpage()
    local existing = M.by_tab[target_tab]
    if existing and not existing.closing then
        return existing
    end
    ensure_cleanup_autocmds()
    local host = {
        tab = target_tab,
        worktree = vim.fn.getcwd(),
        is_standalone = true,
        agent = nil,
    }
    M.by_tab[target_tab] = host
    require("ava-review.views.layout").attach(host)
    return host
end
```

`get_or_create_for_tab` is called lazily by `agent.find_target_for_current(true)` only when a user opens an agent or pastes a valid visual reference in a non-review tab. On first creation, `ensure_cleanup_autocmds` registers a single `ava-review-standalone-agent` augroup handling `TabClosed` (closing any host whose originating tabpage is no longer valid, even when its agent buffer was hidden) and `VimLeavePre` (`M.close_all()`). Attaching `views.layout.attach(host)` keeps vertical standalone splits at their configured `agent_width` when editor splits open or close, without enabling `<C-w>=` layout reset outside review tabs.

```mermaid
%%{init: {'themeVariables': {'fontSize': '15px'}, 'flowchart': {'nodeSpacing': 90, 'rankSpacing': 80}}}%%
stateDiagram-v2
    [*] --> Absent
    Absent --> LiveVisible: Normal #lt;leader#gt;A or valid<br/>Visual #lt;leader#gt;A creates<br/>host and spawns CLI
    LiveVisible --> Closed: TabClosed on originating tab,<br/>VimLeavePre, or close_tab
    LiveVisible --> LiveHidden: Normal #lt;leader#gt;A,<br/>:q, #lt;C-q#gt;, #lt;M-q#gt;,<br/>or toggleterm<br/>open_mapping
    LiveHidden --> LiveVisible: Normal #lt;leader#gt;A<br/>or Visual #lt;leader#gt;A<br/>reuses buffer and job
    LiveHidden --> Closed: TabClosed on originating tab,<br/>VimLeavePre, or close_tab
    LiveHidden --> Exited: Child process terminates<br/>(agent_state.exited = true)
    LiveVisible --> Exited: Child process terminates<br/>(agent_state.exited = true)
    Exited --> LiveVisible: Next ensure_open refreshes<br/>host.worktree from<br/>tab getcwd() and spawns<br/>fresh CLI
    Exited --> Closed: TabClosed on originating tab,<br/>VimLeavePre, or close_tab
    Closed --> [*]: jobstop + 200 ms jobwait,<br/>buf delete, layout.detach,<br/>by_tab cleared
```

> *A standalone host<sup>G11</sup> tracks one tabpage handle across visible, hidden, and respawned states (whether shown in a split or a breakout tab<sup>G3</sup>), and tears down its background job when the originating tab or Neovim closes.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **toggleterm open_mapping** | When `toggleterm.nvim` is installed, its configured toggle shortcut also hides the agent window without stopping the job. |
> | **ensure_open** | Coordinator function in `agent/init.lua` that launches or refocuses the tab's coding agent (§4.2). |
> | **host.worktree** | Working directory passed to the spawned agent CLI, refreshed from the originating tab's `getcwd()`. |
> | **TabClosed / VimLeavePre / close_tab** | Neovim tab-close and editor-exit autocmds, or explicit teardown in `agent/standalone.lua`. |
> | **jobstop + 200 ms jobwait** | Stops the agent process and waits up to 200 ms for it to exit before deleting the terminal buffer (§4.4). |
> | **layout.detach / by_tab** | Detaches split-width tracking in `views/layout.lua` and removes the tab's entry from `agent/standalone.lua`. |

When an action needs to locate the review session<sup>G10</sup> or standalone host<sup>G11</sup> owning the active window, `agent.find_target_for_current(should_create)` checks review sessions first (`find_review_session_for_current`), then standalone hosts (`standalone.find_for_current`), and creates a new standalone host only when neither exists and `should_create == true`. Both lookups scan every entry for a matching agent terminal buffer before falling back to the current tabpage handle, so pressing `<leader>A` inside a breakout tab<sup>G3</sup> (an agent terminal opened in its own tabpage via `agent_direction = "tab"` or `:tab split`) finds its owning session or standalone host, closes the breakout tab, and returns focus to `host.tab`.

### 4.2 Launching a standalone agent skips the review engine RPC, strips `AVA_REVIEW_*` environment variables, and follows tab `:tcd` changes

Once a non-review tab has a standalone host<sup>G11</sup>, opening its coding agent bypasses the review engine<sup>G9</sup>. In `lua/ava-review/agent/init.lua`, `M.ensure_open` accepts either a review session<sup>G10</sup> or a standalone host in its `session` parameter and branches on `session.is_standalone == true` whenever no live agent is running. Instead of waiting asynchronously for a `prepareAgentLaunch` RPC response from the review engine, `ensure_standalone_open` refreshes `session.worktree` from the originating tab's current working directory (`get_standalone_cwd_from_session`), cleans up any exited buffer via `terminal.close`, spawns the CLI synchronously with `{ kind = selected_agent }` (omitting `sessionId` and `isResume`, so `command.create_launch_argv_from_plan` omits Claude's `--session-id` / `--resume` and Codex's `resume <id>`), and immediately invokes `on_ready(agent_state)`.

**File: `lua/ava-review/agent/init.lua`**

```lua {2-4,10-15}
local function create_agent_spawn_env(session, launch_plan)
    if session.is_standalone == true then
        return standalone.create_clean_env(), true
    end
    ...
end

...
local function ensure_standalone_open(session, selected_agent, on_ready, options)
    session.worktree = get_standalone_cwd_from_session(session)
    terminal.close(session, session.agent)
    local agent_state = spawn_agent_terminal(session, { kind = selected_agent }, options)
    if agent_state and on_ready then
        on_ready(agent_state)
    end
end
```

Environment isolation requires both `standalone.create_clean_env()` and `clear_env = true` in `agent/terminal.lua:start_terminal_job`. Passing `env = nil` to `vim.fn.jobstart` inherits Neovim's parent environment verbatim. If Neovim was launched from a shell or review terminal that already exported `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, or `AVA_REVIEW_COMPARISON` (the variables that connect `ava-review` CLI subcommands to an active review engine<sup>G9</sup> socket and state directory), those ambient variables would leak into the standalone agent and point its tools at an unrelated review. Copying `vim.fn.environ()`, clearing those four keys, and passing `clear_env = true` to `jobstart` guarantees those four variables are absent while preserving the rest of the user's shell environment (`PATH`, `HOME`, API keys, and proxy settings).

Refreshing `session.worktree` inside `ensure_standalone_open` handles directory changes between respawns: if a user runs `:tcd` to switch a tab's working directory after an agent exits, the next spawn starts in the new directory rather than the tab's original directory. `get_standalone_cwd_from_session` calls `vim.fn.getcwd(-1, tab_number)` when invoked while another tab (such as a breakout tab<sup>G3</sup>) is current, and `vim.fn.getcwd()` when the originating tab is current.

On the terminal buffer itself, `agent/terminal.lua:attach_window_integrations` passes `should_bind_panel_key = not (type(session) == "table" and session.is_standalone == true)` into `bind_agent_buffer_keys`. Standalone agent buffers still bind `keys.toggle_agent` (`<leader>A`) to hide without quitting, while skipping `keys.toggle_panel` (`gP`) because standalone tabs have no pull-request diff sidebar.

### 4.3 Review-only prompt dispatch helpers move from `agent/init.lua` to `agent/dispatch.lua` without changing behavior

To keep `lua/ava-review/agent/init.lua` focused on host lookup and panel toggling, the review dispatch<sup>G8</sup> helpers (the review-only functions that send automated prompts for `:AvaReview send`, `:AvaReview prep`, `:AvaReview prepass`, and conflict resolution, along with the send-confirmation modal and floating-panel completion notice) moved into `lua/ava-review/agent/dispatch.lua`.

The rewrite is behavior-preserving: every public entry point on `lua/ava-review/agent` (`M.deliver_dispatch`, `M.send`, `M.prep`, `M.prepass`, `M.resolve_conflicts`, and `M.build_background_float_notice_from_config`) keeps its exact signature and delegates to `agent_dispatch`, passing `M.ensure_open` as the first argument to break what would otherwise be a circular `require` between `agent/init.lua` and `agent/dispatch.lua`. Passing an initial prompt as a CLI argument when launching a fresh agent (`can_use_cli_initial_prompt`), pasting prompts into an already-running terminal (`delivery.enqueue_pty_dispatch`), sending `confirmSend` RPC acknowledgments, showing an info toast when a hidden floating agent receives a prompt, and closing any open send-confirmation modal (`session.agent_confirm`) execute the same branch order, guard conditions (`session.closing`, empty `dispatch.prompt`), and fallback values (`config.agent or "claude"`).

### 4.4 Waiting briefly for stopped terminal jobs to exit before deleting their buffer avoids a Neovim 0.11 `term_delayed_free` hang

#### The Problem

When `agent/terminal.lua:M.close` called `vim.fn.jobstop(target.job)` and immediately called `vim.api.nvim_buf_delete(target.buf, { force = true })`, Neovim 0.11 could attempt to free the terminal structure before the child PTY process had exited, causing Neovim to spin in `term_delayed_free` during rapid tab closes (`:tabclose!`) or test teardown.

#### The Solution

**File: `lua/ava-review/agent/terminal.lua`**

```lua {3-6}
function M.close(session, agent_state)
    ...
    if not target.exited and type(target.job) == "number" and target.job > 0 then
        pcall(vim.fn.jobstop, target.job)
        pcall(vim.fn.jobwait, { target.job }, 200)
    end
    ...
end
```

Adding a bounded `vim.fn.jobwait({ target.job }, 200)` directly after `vim.fn.jobstop` gives the OS up to 200 ms to reap the child process before `nvim_win_close` and `nvim_buf_delete` run. In the normal case where the process exits immediately on signal, `jobwait` returns in a few milliseconds; if a process ignores termination, the 200 ms cap prevents `jobwait` itself from hanging indefinitely, though buffer deletion then still proceeds on a live PTY (so the wait narrows rather than completely eliminates the window for unresponsive processes).

## 5. Visual selections and Ex line ranges format file, base-diff, and diff-stream lines as Markdown links and paste them without submitting

Building on the review-or-standalone host<sup>G11</sup> lookup and terminal launch in §4, this strand implements Visual-mode `<leader>A` and ranged `:[range]AvaReview agent` code-reference insertion for both standalone and review tabs.

### 5.1 `agent/reference.lua` extracts file paths from three buffer kinds, groups diff-stream rows by file, and escapes Markdown links

To turn highlighted lines into a Markdown `file:line` link across ordinary files and virtual review buffers, `lua/ava-review/agent/reference.lua` separates thin Neovim editor capture (`capture_visual_selection`, `capture_range_selection`) from pure link construction (`build_from_selection`, `build_stream_references`, `build_reference_link`, `build_insertion_text`).

`capture_visual_selection()` checks `vim.fn.mode(1):sub(1, 1)` for characterwise (`v`), linewise (`V`), or blockwise (`\22` / Ctrl-V) Visual mode, reads `vim.fn.line("v")` and `vim.fn.line(".")` along with the current buffer's `bufname`, `buftype`, and `vim.b[buf].ava_review_base_path` (the repo-relative path that `views/diff/init.lua:open_base` sets on read-only base diff split<sup>G1</sup> buffers), exits Visual mode synchronously via `nvim_feedkeys("<Esc>", "nx", false)`, and returns the normalized selection table (`line1 <= line2`). Exiting Visual mode inside `capture_visual_selection` ensures even an invalid selection on a scratch or sidebar buffer leaves the user in Normal mode.

`build_from_selection(target, selection)` tries three sources in priority order and returns `nil` for everything else (unnamed buffers, `nofile` scratch buffers, `:terminal` buffers, and non-stream `ava-review://` buffers such as the PR sidebar panel):

```mermaid
%%{init: {'themeVariables': {'fontSize': '16px'}, 'flowchart': {'nodeSpacing': 50, 'rankSpacing': 45}}}%%
flowchart TD
    Start["Selection { buf,<br/>line1, line2, bufname,<br/>buftype, base_path }"]
    CheckReal{"buftype == '' and<br/>bufname ~= '' and<br/>not ava-review://?"}
    RealPath["Normalize<br/>fnamemodify(bufname, ':p')<br/>and format single link"]
    CheckBase{"selection.base_path is<br/>non-empty string?"}
    BasePath["Join target.worktree +<br/>base_path and format<br/>single link"]
    CheckStream{"selection.buf ==<br/>target.stream.buffers.main<br/>or .left?"}
    StreamScan["Scan<br/>target.stream.layout.targets[line1..line2],<br/>group contiguous paths,<br/>join links with space"]
    ReturnNil["Return nil (caller warns<br/>without toggling agent)"]

    Start --> CheckReal
    CheckReal -->|"yes"| RealPath
    CheckReal -->|"no"| CheckBase
    CheckBase -->|"yes"| BasePath
    CheckBase -->|"no"| CheckStream
    CheckStream -->|"yes"| StreamScan
    CheckStream -->|"no"| ReturnNil
```

> *Real files resolve without needing a review target; base diff splits<sup>G1</sup> and diff stream<sup>G6</sup> buffers resolve relative paths against `target.worktree`, and non-file buffers return `nil`.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **selection.base_path** | Repo-relative path read from `vim.b[buf].ava_review_base_path` on a base diff split<sup>G1</sup> buffer. |
> | **target.worktree** | Repository root path on the active review session<sup>G10</sup> used to turn relative paths into absolute links. |
> | **stream.buffers.main / .left** | The diff stream's<sup>G6</sup> unified/head buffer and split-mode base buffer, created by `views/stream/init.lua`. |
> | **stream.layout.targets** | Per-row table mapping each rendered diff stream<sup>G6</sup> line number back to `{ path, line }`. |

**File: `lua/ava-review/agent/reference.lua`**

```lua {8-16,18-23}
function M.build_stream_references(worktree, targets, line1, line2)
    if type(targets) ~= "table" or type(line1) ~= "number" or type(line2) ~= "number" then
        return nil
    end
    local start_line, finish_line = normalize_line_span(line1, line2)
    local groups = {}
    local current_group = nil
    for line = start_line, finish_line do
        local row_target = read_stream_target(targets, line)
        if row_target then
            current_group = push_stream_group(groups, current_group, row_target)
        end
    end
    if current_group then
        groups[#groups + 1] = current_group
    end
    ...
    local links = {}
    for _, group in ipairs(groups) do
        local path = build_absolute_path_from_worktree(worktree, group.path)
        links[#links + 1] = M.build_reference_link(path, group.first, group.last)
    end
    return table.concat(links, " ")
end
```

**Worked example 1: Multi-file diff stream<sup>G6</sup> selection.** Suppose `worktree = "/repo"`, the user highlights stream rows `1` through `7`, and `target.stream.layout.targets` contains:

- row `1`: `{ path = "src/a.lua" }` (entry with no numeric `line`)
- row `2`: `{ path = "src/a.lua", line = 5 }`
- row `3`: `{ path = "src/a.lua", line = 6 }`
- row `4`: `{ path = "src/a.lua", line = 8 }`
- row `5`: `nil` (non-line row such as a binary-file note or an expanded inline thread line)
- row `6`: `{ path = "src/b.lua", line = 12 }`
- row `7`: `{ path = "src/b.lua", line = 14 }`

`read_stream_target` skips rows `1` and `5` because neither has a numeric `line`. Rows `2`, `3`, and `4` share `path = "src/a.lua"`, so `push_stream_group` collapses them into `{ path = "src/a.lua", first = 5, last = 8 }`. Row `6` switches path to `"src/b.lua"`, flushing the first group and starting `{ path = "src/b.lua", first = 12, last = 12 }`, which row `7` extends to `last = 14`. Each group resolves against `"/repo"` and formats via `build_reference_link`, producing:

```text
[a.lua:5-8](/repo/src/a.lua:5-8) [b.lua:12-14](/repo/src/b.lua:12-14)
```

A row without a numeric target (such as a `Note` row, an expanded inline thread line, or a malformed target like row `1`) between two rows of the same file keeps `current_group` open and merges them into one min-to-max line span, whereas switching to a different file flushes the current group and starts a new one. If a selection covers only rows with no numeric target, `#groups == 0` and `build_stream_references` returns `nil`. (Real diff-stream file header rows rendered by `render/stream.lua` set `layout.targets[line] = { path = row.path, line = 1 }`, so selecting a file header row resolves to line `1` of that file.)

**Worked example 2: Path escaping and reversed bounds.** Given `absolute_path = "/tmp/my dir/foo[1] (2).lua"`, `first_line = 20`, `last_line = 10`:

1. `normalize_line_span(20, 10)` swaps bounds to `10, 20`, giving suffix `"10-20"` (a single line `10, 10` or `10, nil` produces `"10"`).
2. `escape_markdown_label` escapes `[` and `]` in the basename label: `foo\[1\] (2).lua:10-20`.
3. `escape_markdown_target` percent-encodes spaces (`%20`), tabs (`%09`), `(` (`%28`), and `)` (`%29`) in the link target so Markdown parsers do not break the `(...)` destination: `/tmp/my%20dir/foo[1]%20%282%29.lua:10-20`.
4. Final output: `[foo\[1\] (2).lua:10-20](/tmp/my%20dir/foo[1]%20%282%29.lua:10-20)`.

### 5.2 `delivery.enqueue_pty_insert` reuses the terminal paste-readiness queue and Claude Code's Vim Visual-mode guard without submitting the prompt

To paste visual code references into the agent terminal without adding a separate timer-polled helper, `lua/ava-review/agent/delivery.lua` reuses its stdout-driven delivery queue in `agent_state.pending_dispatches`, adding a boolean `submit` field (`true` for `enqueue_pty_dispatch`, `false` for `enqueue_pty_insert`).

**File: `lua/ava-review/agent/delivery.lua`**

```lua {1,9-11,16-28}
local function paste_and_submit(session, agent_state, dispatch, on_submitted, should_submit)
    if not is_active_target(session, agent_state) then
        return finish_dispatch(agent_state)
    end
    local paste_bytes = M.build_bracketed_paste_from_prompt(dispatch.prompt)
    if not send_terminal_bytes(agent_state, paste_bytes, "could not write prompt to the agent terminal") then
        return finish_dispatch(agent_state)
    end
    if should_submit == false then
        return complete_submitted_dispatch(agent_state, dispatch, on_submitted)
    end
    ...
end

...
function M.enqueue_pty_insert(session, agent_state, text, on_inserted)
    if not is_active_target(session, agent_state) or type(text) ~= "string" or text == "" then
        return
    end
    agent_state.pending_dispatches = agent_state.pending_dispatches or {}
    agent_state.pending_dispatches[#agent_state.pending_dispatches + 1] = {
        session = session,
        dispatch = { prompt = text },
        submit = false,
        on_submitted = on_inserted,
    }
    drain_next_dispatch(agent_state)
end
```

```mermaid
%%{init: {'themeVariables': {'fontSize': '15px'}, 'flowchart': {'rankSpacing': 45}}}%%
stateDiagram-v2
    [*] --> Enqueued: enqueue_pty_insert appends<br/>{ submit = false } to<br/>pending_dispatches
    Enqueued --> CheckingClaudeVim: PTY emits \x1b[?2004h<br/>(+ settle) or fallback<br/>timer fires, and prior<br/>FIFO entry finishes
    CheckingClaudeVim --> ExitingClaudeVisual: Claude Vim mode enabled<br/>and buffer shows -- VISUAL
    CheckingClaudeVim --> Pasting: Otherwise
    ExitingClaudeVisual --> Pasting: Sends \x1b and waits 50 ms
    Pasting --> Completed: Sends \x1b[200~sanitized\x1b[201~#59;<br/>skips submit delay and<br/>submit bytes when<br/>submit == false
    Completed --> [*]: Scrolls to bottom, invokes<br/>on_inserted, drains next<br/>queued entry
```

> *Non-submitting inserts follow the same readiness and FIFO serialization guarantees as `:AvaReview send`, stopping immediately after the bracketed-paste<sup>G2</sup> write.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **pending_dispatches** | FIFO array on `agent_state` shared by submitted review dispatches<sup>G8</sup> and non-submitting visual inserts. |
> | **\x1b[?2004h (+ settle)** | Escape sequence emitted by the CLI when bracketed paste<sup>G2</sup> turns on, followed by `agent_ready_settle_ms`. |
> | **Claude Vim mode<sup>G4</sup> / -- VISUAL** | Claude Code's built-in Vim keybinding mode; when its bottom status lines show `-- VISUAL`, Ava Review sends Escape (`\x1b`) first so pasted text is not treated as Vim commands. |
> | **\x1b[200~...\x1b[201~** | Bracketed paste<sup>G2</sup> start and end escape markers (written `\27` in Lua strings). |
> | **on_inserted** | Optional completion callback passed to `enqueue_pty_insert`, invoked once the bracketed-paste<sup>G2</sup> write finishes. |

Because `enqueue_pty_insert` enters the same `pending_dispatches` queue, a Visual `<leader>A` triggered while a freshly spawned agent is still initializing waits for the CLI to enable bracketed paste<sup>G2</sup> (`\x1b[?2004h` plus `agent_ready_settle_ms`, or the 2500 ms fallback timer) instead of dropping bytes into a shell prompt. Before pasting into Claude Code with Claude Vim mode<sup>G4</sup> enabled, `delivery.lua` also inspects the terminal's bottom status lines for `-- VISUAL` and sends Escape (`\x1b`) first so the pasted link is not consumed as Vim commands. Similarly, a Visual `<leader>A` pressed while a `gS` (`:AvaReview send`) review dispatch<sup>G8</sup> is mid-flight between its paste and its submit sequence waits until the earlier dispatch finishes writing its submit bytes (Enter `\r`, Codex's Tab `\t`, or Claude's Ctrl+X Enter chord), preventing the inserted link from being swallowed into the auto-submitted review prompt. `build_bracketed_paste_from_prompt` strips any raw Escape (`\x1b`) bytes from the pasted text so a file path cannot prematurely close the `\x1b[200~...\x1b[201~` bracketed-paste envelope.

### 5.3 `toggle_or_insert` validates the selection before opening the panel and checks live-agent state before deciding whether to prepend a space

With link formatting (§5.1) and non-submitting terminal pasting (§5.2) in place, `agent.toggle_or_insert` coordinates both while enforcing three ordering guarantees.

**File: `lua/ava-review/agent/init.lua`**

```lua {2-14}
function M.toggle_or_insert(agent_kind, selection)
    if type(selection) == "table" then
        local existing_target = M.find_target_for_current(false)
        local link = reference.build_from_selection(existing_target, selection)
        if not link then
            return ava_review().warn("no file reference for this selection")
        end
        local target = existing_target or M.find_target_for_current(true)
        local should_append = terminal.has_live_agent(target)
        local insertion_text = reference.build_insertion_text(link, should_append)
        return M.ensure_open(target, function(agent_state)
            delivery.enqueue_pty_insert(target, agent_state, insertion_text)
        end, { agent_kind = agent_kind, focus = true })
    end
    local target = M.find_target_for_current(true)
    return M.toggle(target, agent_kind)
end
```

Three ordering invariants hold in `toggle_or_insert`:

1. `find_target_for_current(false)` runs first so validating a selection never creates a standalone host<sup>G11</sup> for an invalid buffer (like an unnamed scratch buffer or the review sidebar panel). When `link` is `nil`, the function emits the warning toast and returns without opening or hiding any panel.
2. `should_append = terminal.has_live_agent(target)` is sampled *before* `M.ensure_open`, because for standalone hosts<sup>G11</sup> `ensure_open` spawns synchronously and invokes its callback immediately with `has_live_agent(target) == true`. Sampling beforehand ensures a freshly launched agent receives the bare link (`[file:1-3](/path:1-3)`), while an already-live agent (visible or hidden) receives a leading space (`" " .. link`) so consecutive visual inserts stay separated by spaces.
3. `M.ensure_open` is called with `focus = true` rather than `M.toggle`, so repeating Visual `<leader>A` while the agent panel is already visible keeps the panel open, moves focus to the prompt, and appends the next reference instead of hiding the panel.

## 6. Global Normal/Visual `<leader>A` shortcuts and the Command Palette expose the coding agent outside review tabs without clobbering user mappings

This section covers the third strand: exposing `<leader>A` and `:AvaReview agent` outside review sessions<sup>G10</sup> while respecting Neovim's global vs buffer-local keymap scoping and the Command Palette's<sup>G5</sup> read-only review guard.

### 6.1 Checking global `<leader>A` ownership with `nvim_get_keymap` prevents buffer-local review mappings from causing user global maps to be deleted

#### The Problem

Review buffers bind `<leader>A` buffer-locally (`nowait = true`) to `<Plug>(ava-review-toggle-agent)` via `keymaps.bind_session_keys`. If a user defines their own global `<leader>A` mapping and later calls `require("ava-review").setup({ keys = { toggle_agent = false } })` while the cursor sits in a review buffer, checking ownership with `vim.fn.maparg("<leader>A", mode, false, true)` returns the buffer-local review mapping (`rhs == "<Plug>(ava-review-toggle-agent)"`) instead of the user's global mapping. Calling `vim.keymap.del(mode, "<leader>A")` on that false positive deletes the user's unrelated global `<leader>A` mapping. The same buffer-local shadowing occurs on plugin reload in `plugin/ava-review.lua` if `vim.fn.maparg("<leader>A", mode) == ""` is checked while a buffer-local mapping is active, causing `plugin/ava-review.lua` to skip installing the default global `<leader>A` mapping even when no global mapping exists.

#### The Solution

Both `plugin/ava-review.lua` (`has_global_keymap`) and `lua/ava-review/keymaps.lua` (`find_global_keymap`) inspect strictly global keymaps by expanding the trigger key sequence (`lhs`, including `<leader>`) into raw terminal bytes with `vim.api.nvim_replace_termcodes(lhs, true, true, true)` and scanning `vim.api.nvim_get_keymap(mode)` for a matching `entry.lhsraw`.

**File: `lua/ava-review/keymaps.lua`**

```lua {1-9,12-19}
local function find_global_keymap(mode, lhs)
    local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
    for _, entry in ipairs(vim.api.nvim_get_keymap(mode)) do
        if entry.lhsraw == target then
            return entry
        end
    end
    return nil
end

local function bind_toggle_agent_key(config)
    if type(bound_toggle_agent_key) == "string" and bound_toggle_agent_key ~= "" then
        for _, mode in ipairs({ "n", "x" }) do
            local existing = find_global_keymap(mode, bound_toggle_agent_key)
            if existing and existing.rhs == "<Plug>(ava-review-toggle-agent)" then
                pcall(vim.keymap.del, mode, bound_toggle_agent_key)
            end
        end
    end
    ...
end
```

In `plugin/ava-review.lua`, `<Plug>(ava-review-toggle-agent)` is now defined for `{ "n", "x" }`, and the default global `<leader>A` mapping is bound in both `"n"` and `"x"` only when `ava-review` has not yet been configured to disable or remap `keys.toggle_agent` and `not has_global_keymap(mode, "<leader>A")`. On review buffers, `keymaps.bind_session_keys` also widens `keys.toggle_agent` from `"n"` to `{ "n", "x" }` so Visual `<leader>A` stays `nowait` on review buffers as well.

### 6.2 Visual `<Plug>` actions and ranged `:AvaReview agent` forward selections into `agent.toggle_or_insert`

Once `<leader>A` is bound globally (§6.1), two command entry points capture the user's selection and feed `session.agent_current(agent_kind, selection)`:

1. **Keymap path (`commands/dispatch.lua:M.action`):** When `name == "toggle_agent"`, `M.action` calls `reference.capture_visual_selection()` and forwards `(nil, selection)` to `session.agent_current`. In Normal mode `capture_visual_selection()` returns `nil`, producing a normal toggle; in Visual mode it captures `{ buf, line1, line2, bufname, buftype, base_path }`, exits Visual mode, and triggers insertion.
2. **Ex command path (`commands/dispatch.lua:dispatch_optional_arg_subcommand`):** For `:[range]AvaReview agent [claude|codex]`, when `command_options.range > 0`, it calls `reference.capture_range_selection(command_options.line1, command_options.line2)` and passes `(agent_kind, selection)` to `session.agent_current`.

`lua/ava-review/session/commands.lua:session_module.agent_current` now delegates directly to `require("ava-review.agent").toggle_or_insert(agent_kind, selection)`, removing the old `no pull request is open in this tab` guard and the duplicate local `find_agent_session` lookup (now unified in `agent.find_target_for_current`).

### 6.3 The Command Palette shows Coding Agent Panel outside reviews while hiding it in read-only crashed review tabs that have no live agent

Three changes bring the interactive Command Palette<sup>G5</sup> (`:AvaReview` / `<leader>a`) into parity with `<leader>A`:

- `lua/ava-review/commands/schema/init.lua`: sets `requires_session = false` on `create_agent_command_spec()` and updates its help text for review and standalone tabs.
- `lua/ava-review/commands/schema/predicates.lua`: updates `is_agent_executable(context)` to:

**File: `lua/ava-review/commands/schema/predicates.lua`**

```lua {2-3}
function M.is_agent_executable(context)
    return type(context) == "table"
        and (context.has_session ~= true or context.is_read_only ~= true or context.has_live_agent == true)
end
```

That predicate permits `agent` outside review sessions<sup>G10</sup> (`has_session ~= true`, including tabs whose pull-request checkout is still loading) and inside healthy review sessions (`is_read_only ~= true`), while still hiding `agent` inside a read-only review tab<sup>G7</sup> whose review engine<sup>G9</sup> crashed and left no live agent process (because no engine is running to answer `prepareAgentLaunch`).

- `lua/ava-review/tui/context.lua`: updates `read_agent_state(current_session)` to fall back to `agent_module.find_target_for_current(false)` when `current_session == nil`. As a result, `context.is_agent_open` and `context.has_live_agent` accurately reflect a live standalone agent, so selecting **Coding Agent Panel** from the palette skips the **Coding Agent Provider** stepper<sup>G12</sup> and toggles the live standalone agent directly.

## 7. Interface changes

Live browser screenshots are not possible because `ava-review.nvim` is a Neovim terminal plugin with no web server or browser interface; the ASCII wireframes below show the updated terminal surfaces.

**1. Command Palette<sup>G5</sup> outside a review session<sup>G10</sup> (`<leader>a` / `:AvaReview`) and its Coding Agent Provider menu (stepper<sup>G12</sup>):**

```text
╭───────────── Ava Review Commands ─────────────╮   ╭────── Coding Agent Provider ──────╮
│ > _                                           │   │ Choose which coding agent CLI to  │
│   Open Pull Request              [open]       │   │ launch in the terminal split.     │
│   Review Current Worktree        [local]      │   │                                   │
│ ▸ Coding Agent Panel             [agent]  <A> │──>│ ▸ Claude Code            [claude] │
│     Open, configure, or hide the interactive  │   │     Launch Claude Code in the     │
│     coding-agent terminal split in a review   │   │     current tab's terminal split. │
│     or standalone tab.                        │   │   Codex                  [codex]  │
│   Keyboard Shortcuts             [keys]       │   ╰───────────────────────────────────╯
╰───────────────────────────────────────────────╯                    <B>

Key:
  <A> Newly visible outside any review session.
  <B> Provider stepper shown only when no live standalone agent exists in the current tab;
      skipped once a standalone agent is running so selecting [agent] toggles immediately.
```

**2. Standalone coding-agent vertical split after Visual `<leader>A` on `chat.lua` lines 1-3:**

```text
┌─ chat.lua (Normal) ─────────┬─ term://claude (Insert) ──────────────────────┐
│ 1 alpha                     │ Claude Code (cwd: tab's getcwd())             │
│ 2 beta                      │                                               │
│ 3 gamma                     │ > [chat.lua:1-3](/path/chat.lua:1-3)_   <C>   │
│ 4 delta                     │                                               │
└─────────────────────────────┴───────────────────────────────────────────────┘
(No PR sidebar panel; ava_review.statusline() remains "")

Key:
  <C> Pasted via bracketed paste with no automatic Enter; a second Visual
      <leader>A keeps the split open and appends " [chat.lua:4](/path/chat.lua:4)".
```

**3. Non-file visual selection warning toast and updated `:AvaReview keys` row:**

```text
                                     ╭─ Ava Review · Warning ───────────────╮
                                     │ no file reference for this selection │ <D>
                                     ╰──────────────────────────────────────╯
Key:
  <D> Top-right amber warning toast shown when Visual <leader>A runs on an unnamed,
      nofile, terminal, or PR sidebar buffer; exits Visual mode without toggling the panel.
```

In `:AvaReview keys` (`lua/ava-review/views/cheatsheet.lua`), the **Review Session<sup>G10</sup> & Agent** section now shows:

```text
Review Session & Agent
  ...
  <leader>A  Toggle coding agent panel anywhere, or insert visual code reference (Normal / Visual)
```

## 8. Decisions

- **Non-review tabs store their standalone coding-agent state in `ava-review.agent.standalone.by_tab` rather than `ava-review.session.by_tab`.** Rejected alternative: inserting a `{ mode = "standalone", client = nil }` table into `session.by_tab`. Separate storage prevents standalone tabs from leaking into `statusline()`, review-only commands, `<C-w>=`, and `:tabnew` review cloning, while duck-typing only the fields `agent/` and `views/layout.lua` read. Revisit if standalone tabs later need shared review-daemon features or statusline integration.
- **Pasting visual code references into the agent terminal reuses `delivery.lua`'s existing paste-readiness queue without submitting, instead of adding a polling loop.** Rejected alternative: a separate timer-polled paste helper for visual references. Sharing `pending_dispatches` guarantees visual inserts wait for `\x1b[?2004h` readiness, exit Claude Vim `-- VISUAL` mode, and serialize behind in-flight `:AvaReview send` dispatches with zero polling loops. Revisit if visual insertion ever needs to preempt queued review dispatches<sup>G8</sup>.
- **Standalone coding-agent processes strip `AVA_REVIEW_*` environment variables by copying `vim.fn.environ()` and passing `clear_env = true` to `jobstart`.** Rejected alternative: passing `env = nil`. Without `clear_env = true`, `jobstart` inherits Neovim's ambient environment, which leaks `AVA_REVIEW_SOCKET`, `AVA_REVIEW_PR`, `AVA_REVIEW_DIR`, or `AVA_REVIEW_COMPARISON` when present in the outer shell. Revisit if Neovim adds a selective env-unset option to `jobstart`.
- **Review-only agent prompt dispatch helpers moved into `lua/ava-review/agent/dispatch.lua` with `ensure_open` passed as a parameter.** Rejected alternative: leaving all dispatch code inside `agent/init.lua` or introducing a cyclic `require("ava-review.agent")` inside `dispatch.lua`. Extraction keeps `agent/init.lua` focused on host lookup and toggling while avoiding circular dependencies. Revisit if `agent/init.lua` shrinks enough that a single coordinator file is simpler.
- **Closing a coding-agent terminal in `agent/terminal.lua:M.close` waits up to 200 ms with `vim.fn.jobwait` after `vim.fn.jobstop` before deleting the buffer.** Rejected alternative: deleting the buffer immediately after `jobstop`. Waiting briefly prevents Neovim 0.11 from spinning in `term_delayed_free` when a buffer is freed before its PTY child exits. Revisit if upstream Neovim resolves `term_delayed_free` and 200 ms shutdown latency becomes noticeable.
- **Global `<leader>A` keymap ownership checks scan `vim.api.nvim_get_keymap(mode)` by expanded raw key bytes (`lhsraw`) rather than calling `vim.fn.maparg`.** Rejected alternative: using `vim.fn.maparg(lhs, mode, false, true)` as `bind_palette_key` does. `maparg` returns buffer-local mappings when present, which would let a review buffer's local `<leader>A` cause `setup({ keys = { toggle_agent = false } })` to delete an unrelated global user map. Revisit when refactoring `bind_palette_key` and `bind_reset_layout_key` to share the same helper.
- **Visual `ga` remains unbound by default, with `<leader>A` serving as the single global Normal and Visual default.** Rejected alternative: binding `ga` in Visual mode by default. `ga` collides with Vim's built-in character-info command and violates the repository's four-tier shortcut convention; users who want it can map `xmap ga <Plug>(ava-review-toggle-agent)`. Revisit only on an explicit user request to change the default binding.

## 9. Deliberately not handled

- **Cross-restart standalone transcript persistence:** Standalone agents launch without `--session-id` or `--resume`, so closing Neovim does not persist or resume standalone conversation IDs.
- **Project-wide shared standalone agent across tabs:** Each non-review tab owns its own standalone host<sup>G11</sup> rooted at that tab's `getcwd()`.
- **`<C-w>=` layout reset on standalone tabs:** Although `views.layout.attach` maintains vertical split widths on topology changes, `<C-w>=` checks `session.current() ~= nil` and falls through to native Neovim window equalization outside review sessions<sup>G10</sup>.
- **Unified global-keymap helper for `palette` and `reset_layout`:** `bind_palette_key` and `bind_reset_layout_key` in `lua/ava-review/keymaps.lua` still use `vim.fn.maparg`; only `bind_toggle_agent_key` and `plugin/ava-review.lua`'s `<leader>A` check use `nvim_get_keymap` (`lhsraw`).
- **Rust engine and JSON-RPC protocol changes:** All changes live in the Lua Neovim adapter, tests, and docs; `PROTOCOL_VERSION` stays `16`.

## 10. Open questions

1. Should `bind_palette_key` and `bind_reset_layout_key` in `lua/ava-review/keymaps.lua` also be switched from `vim.fn.maparg` to `find_global_keymap` in a follow-up (or this branch) for consistency, since `<leader>a` and `<C-w>=` can be shadowed by buffer-local mappings too?
2. On `VimLeavePre`, `standalone.close_all()` calls `terminal.close` sequentially for every open standalone tab, each waiting up to 200 ms in `jobwait` if a child process ignores termination. Is sequential 200 ms teardown per tab acceptable, or should `close_all` issue `jobstop` to all jobs before a single shared `jobwait`?

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. From the repository root, launch Neovim with this worktree on `runtimepath` and open `README.md` outside any review session<sup>G10</sup>:

   ```sh
   nvim --cmd "set rtp+=." README.md
   ```

2. Press `<leader>a` (or run `:AvaReview`) to open the Command Palette<sup>G5</sup>. Confirm **Coding Agent Panel** `[agent]` appears alongside **Open Pull Request**, **Review Current Worktree**, and **Keyboard Shortcuts**. Press `<Esc>` then `q` to close the palette.
3. In Normal mode on `README.md`, press `<leader>A`.
   - **Before this change:** `<leader>A` was unbound outside review buffers, and `:AvaReview agent` reported `no pull request is open in this tab`.
   - **Now:** A vertical coding-agent terminal split opens on the right rooted at the tab's `getcwd()`, with no PR sidebar and an empty `ava_review.statusline()`.
4. Exit terminal Insert mode with `<C-\><C-n>`, press `<leader>A` to hide the agent split without stopping the process, then press `<leader>A` again and confirm the same terminal buffer and process reappear.
5. Open `<leader>a` while the standalone agent is live and select **Coding Agent Panel** `[agent]`. Confirm the **Coding Agent Provider** stepper<sup>G12</sup> is skipped and the panel toggles directly.
6. Return to `README.md`, highlight lines 1 through 3 with `Vjj`, and press `<leader>A`. Confirm Neovim exits Visual mode, focuses the agent terminal, and pastes a Markdown link ending in `:1-3)` with a leading space (since the agent is already live) and without submitting it.
7. Open an unnamed scratch buffer with `:enew`, add two lines, highlight them with `Vj`, and press `<leader>A`. Confirm Neovim exits Visual mode, shows the warning toast `no file reference for this selection`, and leaves the open agent split visible.
8. Open a second tab with `:tabnew`, run `:tcd /tmp`, and press `<leader>A` to spawn a separate standalone agent rooted in `/tmp`. Run `:tabclose!` on the second tab and confirm Tab 1's agent remains alive.
9. Return to `README.md` and run a ranged Ex invocation to test range parity:

   ```vim
   :1,2AvaReview agent
   ```

   Confirm `[README.md:1-2](<absolute-path>/README.md:1-2)` is pasted into the agent prompt with a leading space (since the agent is already live) and without submitting.
10. Run `:AvaReview keys` and confirm the **Review Session<sup>G10</sup> & Agent** section describes `<leader>A` as `Toggle coding agent panel anywhere, or insert visual code reference (Normal / Visual)`.
11. Open a local review tab with `:AvaReview local main`, move to the full branch diff stream<sup>G6</sup> buffer, highlight one or more diff lines in Visual mode, and press `<leader>A`. Confirm the link resolves to the worktree file path and inserts into the review tab's agent panel without creating a standalone host<sup>G11</sup>.
12. Run the automated Lua specs and workspace checks that cover edge cases not easily observed interactively (ambient `AVA_REVIEW_*` env stripping, buffer-local `<leader>A` shadowing, FIFO ordering behind `gS` dispatches, Claude Vim `-- VISUAL` mode exit, and breakout-tab<sup>G3</sup> teardown):

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/agent_reference_spec.lua
    ```

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/agent_delivery_spec.lua
    ```

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/agent_standalone_spec.lua
    ```

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/agent_terminal_spec.lua
    ```

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
    ```

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
    ```

    ```sh
    nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
    ```

    ```sh
    just check
    ```

    Each spec prints `<spec-name>: ok` and `just check` exits `0`.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Base diff split | The read-only left-hand buffer showing the base commit in a side-by-side review diff (tagged with the buffer variable `ava_review_base_path`). Because it has no on-disk file path of its own, code-reference links resolve its relative path against the review's worktree. |
| **G2** Bracketed paste (bracketed-paste) | A terminal mode that wraps pasted text in start and end escape markers (`\x1b[200~` and `\x1b[201~`) so the running CLI treats the block as pasted input rather than typed shortcuts. Ava Review waits until the CLI emits `\x1b[?2004h` (or a fallback timer fires) before pasting into the coding-agent terminal. |
| **G3** Breakout tab (breakout-tab) | A separate Neovim tabpage showing a coding-agent terminal that belongs to another tab, created via `agent_direction = "tab"` or `:tab split`. Pressing `<leader>A` inside a breakout tab closes that tab and returns focus to the originating tab. |
| **G4** Claude Vim mode | Claude Code's built-in Vim keybinding mode inside the coding-agent terminal. When the terminal's bottom status lines show `-- VISUAL`, Ava Review sends Escape and waits 50 ms before pasting so pasted text is not treated as Vim commands. |
| **G5** Command Palette | The floating type-to-filter menu opened with `<leader>a` or bare `:AvaReview` that lists every review and coding-agent command available in the current tab. |
| **G6** Diff stream | The read-only scrolling view (`:AvaReview stream`) showing every changed file in a review in one buffer (unified mode, `stream.buffers.main`) or two scroll-bound buffers (split mode, `stream.buffers.main` and `stream.buffers.left`). Rendered diff rows (file headers, hunk headers, diff lines, and thread banners) map back to a repository file and line number in `stream.layout.targets`, while note rows and expanded inline thread lines have no target entry. |
| **G7** Read-only review tab | A review tab whose background review engine<sup>G9</sup> crashed twice or failed to restart, leaving its existing buffers open for inspection without a live RPC connection (marked `[read-only]` in the statusline). Because no engine is running to launch a new agent, the Command Palette<sup>G5</sup> hides **Coding Agent Panel** unless an agent process is already alive. |
| **G8** Review dispatch | An automated review prompt (from `:AvaReview send`, `:AvaReview prep`, `:AvaReview prepass`, or conflict resolution) prepared by the review engine<sup>G9</sup> and delivered to the coding-agent terminal either as a cold-start Claude CLI argument or via bracketed paste<sup>G2</sup> with an automatic submit keystroke. Dispatches to an already-running terminal are stored in `agent_state.pending_dispatches` alongside non-submitting visual code inserts. |
| **G9** Review engine (review daemon) | The background Rust `ava-review` process attached to a review session<sup>G10</sup> over stdio JSON-RPC. It computes diffs, manages review threads, and answers `prepareAgentLaunch` with session IDs and daemon socket paths, which the Lua plugin combines with review metadata to build `AVA_REVIEW_*` environment variables for review-tab coding agents. |
| **G10** Review session | An active pull-request or local-branch review tracked in `ava-review.session.by_tab` for a Neovim tabpage, backed by a running review engine<sup>G9</sup>, a diff sidebar, and a statusline summary. |
| **G11** Standalone host (standalone coding-agent host) | A lightweight per-tab Lua table (`{ tab, worktree, is_standalone = true, agent }`) stored in `ava-review.agent.standalone.by_tab` for a non-review tab. It provides only the fields read by the agent terminal, delivery, and split-layout modules so a non-review tab can run an agent without registering as a review session<sup>G10</sup>. |
| **G12** Stepper | A sequence of interactive follow-up menus opened by the Command Palette<sup>G5</sup> to collect a command's arguments, such as choosing between Claude Code and Codex in **Coding Agent Provider** before launching a new agent. |

</small>
