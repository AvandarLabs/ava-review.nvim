# Multi-Tab Review Sessions and Diff Sidebar Tab and Split Shortcuts

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>44</td><td>Insertions (+)</td><td>2,945</td></tr>
> <tr><td>Added</td><td>10</td><td>Deletions (-)</td><td>383</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+2,562</td></tr>
> </table>

</small>

## 1. Purpose

While reviewing a pull request or local worktree in Neovim, running `:tabnew` from any window inside a review tab opened an empty plain tab with no diff sidebar<sup>G5</sup>, no diff overlays<sup>G4</sup>, and no connection to the live review engine. Reviewers who wanted to compare two files side by side or keep one file anchored while browsing another had no way to open a second tab inside the same review, and the left diff sidebar could only replace the single main editor window with `<CR>` or `o`.

This change:

- Shares one review engine and synced review data across multiple tabs of the same review while keeping each tab's open files and splits independent (§4).
- Keeps diff overlays<sup>G4</sup> and comment badges intact when multiple tabs view the same file, and starts each tab's coding agent in its own session (§5).
- Duplicates an active review tab's sidebar, editor splits, open agent, and resized pane widths whenever a user runs `:tabnew` inside that tab (§6).
- Adds configurable `<C-t>`, `<C-v>`, and `<C-x>` shortcuts in the diff sidebar<sup>G5</sup> to open files, diff summary<sup>G7</sup>, or PR conversation<sup>G12</sup> in a new tab or split (§7).

## 2. Background technical context

```text
crates/
├── review-core/          (changed)
└── review-rpc/           (changed)
lua/ava-review/
├── rpc.lua               (changed)
├── session/              (changed)
│   ├── core.lua          (new)
│   └── clone/            (new)
├── agent/                (changed)
└── views/
    ├── loading.lua
    ├── layout.lua        (changed)
    ├── main_window.lua   (changed)
    ├── panel/            (changed)
    ├── diff/             (changed)
    ├── stream/           (changed)
    └── conversation/     (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| `review-core` | The Rust review engine (`ReviewSession`) that owns files, diffs, comments, and agent launch plans<sup>G1</sup> (UUID, resume flag, socket). Persists `session.json`, `viewed.json`, `github.json`, `local.json`, and `rounds.jsonl` through its `ReviewStore` port (backed on disk by `review-store-fs`). |
| `review-rpc` | The JSON-RPC server and protocol (`PROTOCOL_VERSION`) run by `ava-review serve` over stdio and a Unix socket. Routes requests from Neovim and coding agents to `review-core`. |
| `rpc.lua` | Neovim's stdio JSON-RPC client over `jobstart`. Connects `session` to `ava-review serve` and defines `PROTOCOL_VERSION` (verified by `session/engine.lua` during handshake). |
| `session` | Tracks open tabs in `session.by_tab`, starts reviews (`open.lua`), and runs `:AvaReview` actions (`commands.lua`). Manages `ava-review serve` (`engine.lua`) via `rpc.lua` and redraws views. |
| `core.lua` | Separates review-wide data (`ReviewCore`) from each tab's windows and local filters (`TabSession`) behind a Lua metatable proxy so sibling tabs<sup>G16</sup> share one engine process. |
| `clone` | Intercepts `:tabnew` to duplicate a tab's diff sidebar<sup>G5</sup>, editor splits, and agent panel<sup>G2</sup> into a sibling tab<sup>G16</sup> on the same `ReviewCore`. Also provides `open_in_new_tab` for sidebar `<C-t>` around a chosen target. |
| `agent` | Runs each tab's Claude or Codex terminal inside Neovim. Requests launch plans via `prepareAgentLaunch` and calls `layout.lua` when opening the terminal. |
| `loading.lua` | The 4-stage loading screen shown in a new PR tab during checkout and first sync. Captures the pending session table from `session/open.lua` in its spinner timer and `BufWipeout` callback until the first diff stream<sup>G6</sup> renders or loading closes. |
| `layout.lua` | Recalculates and enforces diff sidebar<sup>G5</sup>, editor, and vertical agent split widths when windows open, close, or resize. Reports editor focus changes to `main_window.lua`. |
| `main_window.lua` | Finds and splits the editor area beside side windows<sup>G17</sup> (sidebar, agent, split-diff base, split-stream left panes<sup>G19</sup> marked `ava_review_side`, and floating modals). Validates worktree file paths before opening them. |
| `panel` | The left diff sidebar<sup>G5</sup> listing changed files, directories, the `u` unviewed filter<sup>G22</sup>, Diff summary<sup>G7</sup>, and PR conversation<sup>G12</sup> rows. Opens selected items through `main_window.lua` or `clone`. |
| `diff` | Draws unified diff overlays<sup>G4</sup> or split `ava-review://base/...` windows and comment badges on file buffers. Sends updated line numbers for moved local comments to the engine on save (`write_hook.lua`). |
| `stream` | Draws the full-branch diff stream<sup>G6</sup> (`ava-review://stream/...`, unified or split, `:AvaReview stream`) inside an editor window, populated by the engine's `stream` RPC. |
| `conversation` | Draws the unified Diff summary<sup>G7</sup> and PR conversation<sup>G12</sup> (or Local Notes) buffer (`ava-review://conversation/...`) in an editor window, scrolling to line 1 for Diff summary or the conversation heading for PR conversation. |

</small>

## 3. Shape of the solution

This branch introduces four connected pieces across the Rust review engine and the Neovim Lua plugin. Strands §4 and §5 decouple review-wide state from tab-local windows so multiple Neovim tabs can safely share one engine process and Neovim's buffer-scoped diff overlays<sup>G4</sup> while running isolated coding-agent terminals. Strand §6 builds on that foundation by intercepting user `:tabnew` commands to mirror an active tab's visual layout, and Strand §7 reuses the same tab-cloning helper for `<C-t>` while adding `<C-v>` and `<C-x>` shortcuts in the diff sidebar<sup>G5</sup> that validate file paths before splitting and keep split-diff base and file panes paired regardless of `splitright` or `splitbelow`.

```mermaid
%%{init: {'flowchart': {'wrappingWidth': 340}}}%%
flowchart TD
  Engine["Rust ava-review serve engine<br/>one process per PR or local worktree<br/>protocol v14 prepareAgentLaunch fresh"]
  Core["Lua ReviewCore<br/>owns RPC client, synced PR/worktree view,<br/>tabs map, single file-save BufWritePost hook"]
  Tab1["Tab 1 TabSession facade<br/>diff sidebar (Ctrl-v / Ctrl-x splits),<br/>editor splits, u unviewed filter,<br/>resumable primary agent terminal"]
  Tab2["Tab 2 TabSession facade<br/>cloned diff sidebar, editor splits,<br/>u unviewed filter, fresh agent terminal"]
  Clone["Tab cloner<br/>TabLeave to TabNewEntered pipeline,<br/>sidebar Ctrl-t new-tab open"]

  Engine -->|"JSON-RPC events<br/>and responses"| Core
  Core -->|"metatable proxy and<br/>fan-out redraws"| Tab1
  Core -->|"metatable proxy and<br/>fan-out redraws"| Tab2
  Tab1 -->|"tabnew or Ctrl-t"| Clone
  Clone -->|"attaches sibling facade<br/>and fresh agent"| Tab2
  Tab2 -->|"prepareAgentLaunch<br/>fresh=true"| Engine
```

> *One Rust engine process and one Lua `ReviewCore` serve every sibling tab<sup>G16</sup> of a review: synced review data fans out to all tabs, while window layouts and coding-agent sessions remain isolated per tab.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **ReviewCore** | Shared Lua table holding one review's engine client, synced PR state, and sibling tab<sup>G16</sup> map. |
> | **TabSession** | Per-tab Lua facade that forwards shared review fields to `ReviewCore` and keeps window state local. |
> | **prepareAgentLaunch (fresh=true)** | Optional protocol v14<sup>G14</sup> parameter on `prepareAgentLaunch` that allocates a new coding-agent UUID without overwriting the review's saved session ID in `session.json`. |
> | **TabLeave / TabNewEntered** | Neovim tab autocmd events fired when leaving a source tab and after entering a newly created tab. |

## 4. One shared Lua core and engine process serve all tabs of a review while each tab keeps its own windows

This first strand separates review-wide data from tab-local windows so multiple Neovim tabs can share one review. Before this change, every review stored one flat Lua table in `session.by_tab[tab]` that mixed the engine process, RPC client, and synced PR data with tab-local window handles. Splitting that table into one shared `ReviewCore` and per-tab `TabSession` facades keeps viewed marks<sup>G23</sup>, collapsed directories, and comments synchronized across sibling tabs<sup>G16</sup> while ensuring closing one tab never stops the engine or breaks callbacks for the remaining tabs.

### 4.1 A Lua metatable proxy on each tab's session table keeps existing view modules working unchanged

To keep existing view modules working without changing their single-`session` signatures, `lua/ava-review/session/core.lua` proxies shared fields through a metatable. View modules read review-wide fields such as `session.client` (the RPC client), `session.view` (the engine's latest synced review snapshot), and `session.threads_expanded` (whether inline comment threads are expanded) directly off the `session` table passed to them.

**File: `lua/ava-review/session/core.lua`**

```lua {1,17-20,24-31}
M.SHARED_CORE_KEYS = {
    client = true,
    view = true,
    worktree = true,
    ...
    is_read_only = true,
    has_restarted = true,
    threads_expanded = true,
    buf_threads = true,
    local_anchor_marks = true,
    ...
    last_stream = true,
}

local TAB_SESSION_MT = {
    __index = function(self, key)
        if M.SHARED_CORE_KEYS[key] then
            local core = rawget(self, "core")
            return core and core[key] or nil
        end
        return nil
    end,
    __newindex = function(self, key, value)
        if M.SHARED_CORE_KEYS[key] then
            local core = rawget(self, "core")
            if core then
                core[key] = value
                return
            end
        end
        rawset(self, key, value)
    end,
}
```

Any key listed in `SHARED_CORE_KEYS` reads from and writes directly to `core`, so updating `session.view`, `session.threads_expanded`, `session.buf_threads` (cached threads per buffer), `session.local_anchor_marks` (extmarks<sup>G8</sup> tracking local comment line numbers), or `session.is_read_only` (crash-fallback read-only mode<sup>G15</sup>, §4.3) from any tab becomes immediately visible to every sibling tab<sup>G16</sup>. Any key absent from `SHARED_CORE_KEYS` - including `tab`, `panel`, `diff`, `stream`, `conversation`, `agent`, `panel_hide_viewed` (the sidebar unviewed filter<sup>G22</sup>), `last_editor_win` (§7.2), and `pending_clone_widths` (§6.4) - is stored with `rawset` on that tab's own table.

When `create_tab_session` upgrades an existing pending loading tab created by `session/open.lua`, it takes that placeholder table via `opts.target_table` and mutates it in place after clearing any pre-populated shared keys (such as `number` and `repo`) via `clear_shared_keys` so Lua's `__index` and `__newindex` metamethods intercept subsequent reads and writes on them. Upgrading in place is required because `views/loading.lua` captures the `pending_session` table reference inside its spinner timer and `BufWipeout` callback; allocating a new table would leave those closures pointing at a detached table. Plain-table unit test doubles that lack a `core` field still work because `core.list_tabs` falls back to returning `{ session }`.

### 4.2 Multiple tabs of the same review use tab-suffixed virtual buffer names without colliding with same-number PRs in other repos

Each review tab needs a unique buffer-name suffix (`buf_key`) for its virtual UI buffers (`ava-review://panel/<key>`, `ava-review://stream/<key>`, `ava-review://base/<key>/<path>`, `ava-review://conversation/<key>`), because Neovim rejects duplicate buffer names with error `E95`. Because two tabs of the same review share `number` and `repo`, `lua/ava-review/session/buf_key.lua` checks whether the tab already using the bare PR number belongs to the same `ReviewCore` before falling back to a repository slug.

**File: `lua/ava-review/session/buf_key.lua`**

```lua {4,9-19}
function M.build_buf_key_from_session(session_mod, session)
    ...
    local base_key = tostring(session.number)
    local owner = find_buf_key_owner(session_mod, session, base_key)
    if owner == nil and not is_buf_key_taken(session_mod, session, base_key) then
        session.buf_key_value = base_key
        return base_key
    end
    if owner == nil or not core_mod.is_same_review(session, owner) then
        local repo_slug = sanitize_repo_for_buf_key(session.repo)
        local repo_key = repo_slug and (repo_slug .. "-" .. base_key) or nil
        if repo_key and not is_buf_key_taken(session_mod, session, repo_key) then
            session.buf_key_value = repo_key
            return repo_key
        end
    end
    local tab_key = base_key .. "-tab" .. tostring(session.tab or 0)
    session.buf_key_value = tab_key
    return tab_key
end
```

When Tab 1 opens PR #7 in `octo/widgets`, it claims `"7"`. When Tab 2 clones that same PR #7, `is_same_review` returns `true` (identical `core` pointer), so it skips the repo-slug branch and immediately assigns `"7-tab<tab_handle>"`; keeping `<repo>-<pr>` for cross-repo collisions avoids giving sibling tabs<sup>G16</sup> a cross-repo name and works without collision for three or more tabs of the same PR. A separate review of PR #7 in another repository `other/widgets` sees `is_same_review == false` and claims `"other-widgets-7"`; if that second review is later cloned into Tab 3, `repo_key` is already taken so Tab 3 also falls through to `"7-tab<tab_handle>"`, which remains globally unique because Neovim tabpage handles are unique per instance. Local reviews continue using `"local-<tab_handle>"`, which is already unique per tab.

### 4.3 Engine callbacks resolve an active tab through the shared core table so the engine process shuts down only when the last tab closes

If engine callbacks in `lua/ava-review/session/engine.lua` closed directly over the first `TabSession`, closing Tab 1 while Tab 2 stayed open would leave notifications and unexpected-exit handlers checking `tab1.closing == true` and dropping every subsequent event. Instead, both `engine.spawn` and `handshake` capture `core` and resolve an active tab on every callback via `core_mod.find_preferred_tab(core)` (which prefers the currently focused tab if it belongs to `core`, or falls back to the first valid non-closing tab in ascending handle order), while `is_target_closing` in `engine.lua` and `handle_unexpected_exit` in `lua/ava-review/session/crash.lua` check `core.closing` rather than `tab.closing` so closing one tab never silences the remaining sibling tabs<sup>G16</sup>.

```mermaid
%%{init: {'layout': 'elk'}}%%
stateDiagram-v2
  [*] --> PendingCheckout: :AvaReview open creates<br/>loading tab
  PendingCheckout --> Active: checkout and handshake<br/>succeed (1 tab)
  [*] --> Active: :AvaReview local creates<br/>core (1 tab)
  Active --> Active: tabnew or Ctrl-t<br/>attaches sibling tab<br/>(tabs + 1)
  Active --> Active: Jpr close or tabclose<br/>while tabs > 1<br/>(detaches tab only)
  Active --> RestartingOnce: unexpected engine exit<br/>(first crash)
  RestartingOnce --> Active: respawn and handshake<br/>succeed (refreshes all tabs)
  RestartingOnce --> ReadOnly: respawn fails, handshake<br/>fails, or crashes again
  Active --> ReadOnly: second crash<br/>(has_restarted is true)
  ReadOnly --> Closed: last tab closes
  Active --> Closed: last tab closes<br/>(shutdown_core<br/>stops engine)
  Closed --> [*]
```

> *The shared engine stays alive across tab additions and individual tab closes until the last sibling tab<sup>G16</sup> detaches; a second crash switches every sibling tab to read-only mode<sup>G15</sup> together.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **PendingCheckout** | Loading tab running `ava-review checkout` before upgrading in place into `Active` (§4.1); cloning skips tabs until `ready == true`. |
> | **RestartingOnce** | Transient recovery state during the single automatic engine respawn and handshake attempt after a first crash. |
> | **has_restarted** | Shared `ReviewCore` flag set after the first crash so a second crash enters read-only mode<sup>G15</sup> instead of looping. |
> | **ReadOnly** | Read-only mode<sup>G15</sup> entered after a second crash, failed respawn, or failed restart handshake: cached views stay open while engine requests and review mutations are blocked. |
> | **shutdown_core** | Cancels the shared diff-stream progress toast, detaches the core's `BufWritePost` augroup, sends `shutdown`, and stops `ava-review serve`. |

Each state-changing JSON-RPC event from the engine (`synced`, `viewedChanged`, `threadsChanged`, `filesChanged`, `agentRound`, `agentReplied`, `agentPrepassWritten`, `worktreeStatusChanged`, `headMoved`, `syncFailed`) updates the shared `core.view` (or `core.view.sync` on `syncFailed`) once and iterates `core_mod.list_tabs(session)` to redraw the affected views in every tab (the diff sidebar<sup>G5</sup> for all ten events, plus diff overlays<sup>G4</sup>, diff stream<sup>G6</sup>, PR conversation<sup>G12</sup>, and open thread popups where that event changes them). User-facing toasts, GitHub auth recovery prompts (deduplicated per review via `"sync:core-" .. core.id` in `ava-review.auth.prompt_and_resume` so repeated `syncFailed` events queue one retry per review instead of one per tab), and fast-forward merge-conflict prompts (`vim.ui.select` on `headMoved`) fire once per `ReviewCore`.

Directory collapse changes (`setCollapsed`) call `session.show_panel_only(session, updated_view)` so every sibling diff sidebar<sup>G5</sup> redraws the collapsed folder immediately without triggering diff stream<sup>G6</sup> refreshes. On teardown, `session.forget_tab` closes only the calling tab's views and agent panel<sup>G2</sup>; `engine.shutdown_core(core)` cancels any active diff-stream progress toast (`core.stream_progress_handle`), removes the core's shared file-save `BufWritePost` augroup (§5.1), sends `shutdown`, and stops the engine process only when `core_mod.detach_tab` reports zero remaining live tabs.

## 5. Shared file buffers retain diff highlights across tabs while each tab runs an isolated coding-agent session

Splitting `ReviewCore` from `TabSession` (§4) is not enough on its own, because multi-tab editing in Neovim introduces two shared-resource hazards: two tabs viewing the same file share one Neovim buffer ID (and therefore one set of diff and comment-thread extmarks<sup>G8</sup>), whereas two tabs with open agent panels<sup>G2</sup> must never share one coding-agent terminal or overwrite the review's saved primary agent session<sup>G13</sup> ID. This second strand isolates both.

### 5.1 Diff highlights and comment badges on a shared file buffer stay visible when another tab closes, and saving sends moved local comment lines to the engine once

In Neovim, diff overlays<sup>G4</sup> (`ava-review-diff` extmarks<sup>G8</sup>), unified foreground contrast highlights, and thread badges<sup>G20</sup> (`ava-review-threads` extmarks) attach to the buffer handle rather than the window handle. If Tab 1 and Tab 2 both display `README.md` in unified diff mode<sup>G21</sup> and Tab 1 navigates away or closes, clearing buffer extmarks whenever Tab 1's window clears would strip Tab 2's diff overlays and comment badges.

**File: `lua/ava-review/views/diff/init.lua`**

```lua {2,4-6,16-17,19-25}
local function is_buffer_drawn(session, buf)
    for _, tab_session in ipairs(core_mod.list_tabs(session)) do
        if tab_session.diff then
            for _, applied in pairs(tab_session.diff.applied) do
                if applied.buf == buf then
                    return true
                end
            end
        end
    end
    return false
end

function M.clear(session, win)
    ...
    local applied = session.diff.applied[win]
    session.diff.applied[win] = nil
    ...
    if applied and not is_buffer_drawn(session, applied.buf) then
        if vim.api.nvim_buf_is_valid(applied.buf) then
            vim.api.nvim_buf_clear_namespace(applied.buf, namespace, 0, -1)
        end
        diff_contrast.clear_buffer(applied.buf)
        threads.clear_buffer(session, applied.buf)
    end
    ...
end
```

`diff.clear` removes `win` from `session.diff.applied` first and then calls `is_buffer_drawn(session, applied.buf)` across every live sibling tab<sup>G16</sup> before wiping buffer-level diff extmarks<sup>G8</sup>, contrast highlights, or thread metadata (`ava-review-threads` and `ava-review-local-anchors` extmarks plus cached `buf_threads` and `local_anchor_marks` entries). In split diff mode<sup>G18</sup>, each tab still creates its own `ava-review://base/<buf_key>/<path>` buffer and base window<sup>G3</sup>, so closing Tab 1 tears down only Tab 1's base window while leaving Tab 2's base pane and shared file buffer marks intact.

Separately, attaching a `BufWritePost` autocmd to every tab's augroup would send duplicate `updateLocalAnchors` RPCs on every `:w`, while attaching it only to Tab 1's augroup would stop firing once Tab 1 closed while Tab 2 stayed open. `lua/ava-review/views/diff/write_hook.lua` moves `BufWritePost` ownership onto `core.buf_write_group` (one augroup per `ReviewCore`, cleaned up by `engine.shutdown_core` when the last tab closes). On save, `handle_buf_write` reads the updated line ranges of any moved local comment anchors<sup>G11</sup> on that buffer, sends one `updateLocalAnchors` RPC to the engine when any anchor shifted, and then calls `refresh_buffer_across_tabs` followed by `stream.refresh` for every sibling tab<sup>G16</sup>. `refresh_buffer_across_tabs` clears every window displaying the saved buffer in unified diff mode<sup>G21</sup> across all sibling tabs before re-applying diff overlays<sup>G4</sup> so `is_buffer_drawn` allows the stale buffer extmarks<sup>G8</sup> to be wiped before redrawing.

### 5.2 JSON-RPC protocol v14 adds a `fresh` flag to `prepareAgentLaunch` so cloned tabs start a separate coding-agent session without overwriting the review's saved session ID

To keep each tab's coding-agent terminal<sup>G2</sup> in its own conversation, protocol v14<sup>G14</sup> lets cloned tabs start a fresh agent session<sup>G10</sup> without touching the review's saved primary agent session<sup>G13</sup>. Previously, `ReviewSession::prepare_agent_launch` persisted a single primary `agent_session_id` and `agent_kind` in `session.json` (used to resume that review's conversation across Neovim restarts) and returned `is_resume = true` on subsequent calls for the same agent kind. If a cloned tab called `prepareAgentLaunch` with that behavior, both tabs would launch with the same session UUID (Claude's `--resume <uuid>` or `--session-id <uuid>`, or Codex's `resume <uuid>`), colliding on one live agent conversation, or a cloned tab launching an agent before Tab 1 would claim and persist that primary agent session.

**File: `crates/review-core/src/session/agent_loop.rs`**

```rust {4-8,12-13}
impl ReviewSession {
    ...
    pub fn prepare_agent_launch_fresh(&mut self, kind: AgentKind) -> Result<AgentLaunchPlan> {
        let mut updated_saved = self.saved.clone();
        updated_saved.local.next_local_id += 1;
        let session_id = self.allocate_agent_session_id(updated_saved.local.next_local_id);
        self.ports.store.save(&updated_saved)?;
        self.saved = updated_saved;
        Ok(AgentLaunchPlan {
            kind,
            session_id,
            is_resume: false,
            socket: self.saved.session.socket.clone(),
            profile: AgentProfile::from_kind(kind),
        })
    }
}
```

`prepare_agent_launch_fresh` increments and persists `saved.local.next_local_id` (the review's monotonic local-ID counter in `local.json`, leaving in-memory state unchanged if `store.save` fails), generates a distinct RFC 4122 v4 UUID from `(seed, now, next_local_id)` (where `seed` is the PR number or a hash of the local worktree context), returns an agent launch plan<sup>G1</sup> with `is_resume: false` and the shared `ava-review serve` Unix socket path, and leaves `saved.session.agent_session_id` and `saved.session.agent_kind` in `session.json` untouched. `crates/review-rpc/src/server/agent.rs` reads optional `fresh` via `get_optional_bool_from_params` and dispatches to `prepare_agent_launch_fresh` when `fresh == true`, rejecting non-boolean, non-null values with JSON-RPC `-32602` (`INVALID_PARAMS`). Both `crates/review-rpc/src/protocol.rs` and `lua/ava-review/rpc.lua` bump `PROTOCOL_VERSION` from `13` to `14` so mismatched engine binaries fail fast at handshake.

On the Lua side, `lua/ava-review/agent/init.lua` determines whether to send `fresh = true` before every `prepareAgentLaunch` call:

**File: `lua/ava-review/agent/init.lua`**

```lua {2-4,9-13}
local function should_request_fresh_session(session, opts)
    if opts.fresh == true or session.is_cloned == true then
        return true
    end
    local core = core_mod.get_core(session)
    if core == nil then
        return false
    end
    if core.primary_agent_tab ~= nil and core.primary_agent_tab ~= session.tab then
        return true
    end
    core.primary_agent_tab = session.tab
    return false
end
```

Checking `session.is_cloned` first stops a cloned tab from claiming `core.primary_agent_tab` before Tab 1 opens an agent, while `core.primary_agent_tab` adds a second per-core guard so at most one non-cloned tab can ever claim the primary agent session<sup>G13</sup>. Trace of the ordering edge case where a cloned tab opens an agent before Tab 1 ever opens one:

1. Tab 1 starts via `:AvaReview open 7`: `tab1.is_cloned = false`, `core.primary_agent_tab = nil`, `session.json` has `agent_session_id = None`.
2. User clones Tab 2 (`tab2.is_cloned = true`) and presses `ga` (toggle agent panel<sup>G2</sup>) in Tab 2 first. `should_request_fresh_session` returns `true` on `tab2.is_cloned` without setting `core.primary_agent_tab`, sends `{"agent":"claude","fresh":true}`, and gets fresh UUID `U_2` with `isResume = false`; `session.json` still has `agent_session_id = None`.
3. User returns to Tab 1 and presses `ga`. `should_request_fresh_session` sets `core.primary_agent_tab = tab1.tab`, returns `false`, sends `{"agent":"claude"}`, and gets primary UUID `U_1` persisted in `session.json`.
4. If Tab 2's agent exits and the user restarts it in Tab 2, `tab2.is_cloned == true` sends `fresh = true` again and receives `U_3`, never attaching to Tab 1's `U_1`.

`lua/ava-review/agent/terminal.lua` and `lua/ava-review/agent/window.lua` also prefer the current window and then the owning tab in `find_agent_window(agent_state, target_tab)` before falling back to other tabs, honor optional `direction`, `width`, and `height` overrides for cloned agent panels<sup>G2</sup>, and wrap `agent_direction = "tab"` (opening the agent panel in its own dedicated Neovim tab) in `clone.with_internal_tabnew` (§6.2) so opening a dedicated agent tab never triggers review cloning.

## 6. Running `:tabnew` inside a review tab duplicates its sidebar, editor splits, and open agent through a four-event autocmd pipeline

Neovim exposes no single "user ran `:tabnew`" hook: `:tabnew`, `:tabnew <file>`, `:tab split`, `<C-w>T` (moving an existing window into a new tab), and plugin-initiated `vim.cmd("tabnew")` calls all fire the same tab autocmd event types (`TabLeave`, `TabNew`, `TabEnter`, `TabNewEntered`). Building on the shared core and isolated agent sessions (§4-§5), this third strand separates user `:tabnew` commands from `<C-w>T` window moves and plugin-initiated `:tabnew` calls, reconstructs nested editor split layouts and review UI views, and preserves manually resized pane widths without breaking later diff sidebar<sup>G5</sup> (`gP`) or agent panel<sup>G2</sup> (`ga`) toggles.

### 6.1 Snapshotting the source tab on `TabLeave` and pinning it on `TabNew` lets `TabNewEntered` classify user `:tabnew` commands

Listening only to `TabNew` or `TabNewEntered` fails for two reasons: by `TabNewEntered` the source tab's current window is no longer active, so the plugin can no longer read which kind of window had focus (editor pane, diff sidebar<sup>G5</sup>, agent panel<sup>G2</sup>, or floating modal - the source tab's focus role<sup>G9</sup>), and moving a window out with `<C-w>T` fires those same four event types (with an extra round-trip back to the source tab to close the moved window) and ends on `TabNewEntered` like `:tabnew`. `lua/ava-review/session/clone/init.lua` therefore runs a four-step pipeline on the `ava-review-session` augroup, suppressed whenever a re-entrant depth counter (`internal_tabnew_depth > 0`, managed by `with_internal_tabnew`, §6.2) marks a plugin-initiated `:tabnew`.

```mermaid
%%{init: {'flowchart': {'wrappingWidth': 340}}}%%
flowchart TD
  S1["Step 1: TabLeave<br/>snapshot ready source tab<br/>into last_leave_snapshot"]
  S2["Step 2: TabNew<br/>move last_leave_snapshot<br/>into pending_clone_by_tab new_tab"]
  S3["Step 3: TabEnter<br/>clear last_leave_snapshot<br/>when entering a non-pending tab"]
  S4["Step 4: TabNewEntered<br/>pop pending snapshot, check moved<br/>window and UI buffer, run clone_into_tab"]

  S1 -->|"ordinary tab switch (gt)"| S3
  S1 -->|":tabnew, :tab split,<br/>or Ctrl-w T"| S2
  S2 -->|"TabEnter is a no-op<br/>for pending tab"| S4
```

> *Pinning the snapshot on `TabNew` and evaluating the new buffer on `TabNewEntered` separates ordinary tab switches (`gt`), `<C-w>T` window moves, `:tabnew <file>`, and bare `:tabnew`.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **ready source tab** | A registered `TabSession` whose engine handshake has finished (`ready == true`) and is not closing. |
> | **last_leave_snapshot** | Module-level staging slot holding the visual snapshot captured when leaving a ready review tab. |
> | **pending_clone_by_tab** | Per-tab map keyed by `new_tab` handle that pins a snapshot across `TabNew` to `TabNewEntered`. |
> | **clone_into_tab** | Builds the cloned tab's diff sidebar<sup>G5</sup>, editor splits, and fresh agent session<sup>G10</sup> from the captured snapshot. |
> | **Ctrl-w T** | Vim shortcut that moves the current window out of its tab into a new tab. |

#### Step 1. `handle_tab_leave` (`TabLeave`)

When no plugin-initiated `:tabnew` is active (`internal_tabnew_depth == 0`) and the tab the user is leaving holds a loaded, non-closing `TabSession` (`source_session.ready == true`), `handle_tab_leave` calls `snapshot.capture_tab_snapshot(source_session)` to record its windows, widths, and focus role<sup>G9</sup>, storing the result in `last_leave_snapshot`. Capturing here is required because `nvim_get_current_win()` still points at the window the user ran `:tabnew` from (editor pane, diff sidebar<sup>G5</sup>, agent panel<sup>G2</sup>, or a transient float). If the user is leaving a non-review tab, `handle_tab_leave` clears `last_leave_snapshot = nil`.

#### Step 2. `handle_tab_new` (`TabNew`)

`handle_tab_new` runs only when Neovim creates a new tabpage (`new_tab`) outside a plugin-initiated `:tabnew` (`internal_tabnew_depth == 0`). When `last_leave_snapshot` holds a still-valid source tab, it moves `last_leave_snapshot` into `pending_clone_by_tab[new_tab]` and resets `last_leave_snapshot = nil`. Pinning onto `pending_clone_by_tab[new_tab]` here is required for `<C-w>T`, where Neovim fires `TabLeave` (source) -> `TabNew` (new tab) -> `TabEnter` and `TabLeave` (new tab) -> `TabEnter` (source, where Neovim closes the moved window) -> `TabLeave` (source) -> `TabEnter` and `TabNewEntered` (new tab); without moving the snapshot into `pending_clone_by_tab[new_tab]` on `TabNew`, that second `TabLeave` on the source tab would overwrite `last_leave_snapshot` after the moved window was already closed.

#### Step 3. `handle_tab_enter` (`TabEnter`)

When Neovim enters a tabpage that has no entry in `pending_clone_by_tab`, `handle_tab_enter` clears `last_leave_snapshot = nil`. This defensive cleanup ensures a snapshot captured while leaving a review tab never lingers past an ordinary tab switch (for example if a subsequent plugin or `:noautocmd` sequence opens a new tab from a plain tab without firing `TabLeave`).

#### Step 4. `handle_tab_new_entered` (`TabNewEntered`)

`handle_tab_new_entered` pops the saved snapshot from `pending_clone_by_tab[new_tab]`, verifies that the source tab is still valid and registered in `session.by_tab`, and inspects `initial_buf = nvim_get_current_buf()` (already loaded by `TabNewEntered`) to choose the clone action:

| Trigger from inside review tab | `initial_buf` on `TabNewEntered` | Window moved out of source tab (`is_window_moved_out`, §6.2) | Keep new tab's buffer (`keep_initial_buf`) | Result in new tab |
| --- | --- | --- | --- | --- |
| `:tabnew` (bare) | clean empty unnamed buffer | `false` | `false` | Full layout clone (diff sidebar<sup>G5</sup>, editor splits, fresh agent session<sup>G10</sup> if open) |
| `:tabnew src/main.lua` / `:tabedit src/main.lua` | `src/main.lua` | `false` | `true` | Cloned diff sidebar<sup>G5</sup>, diff overlays<sup>G4</sup>, and fresh agent session<sup>G10</sup> around `src/main.lua`, focused on `src/main.lua` |
| `:tab split` on diff sidebar<sup>G5</sup>, diff stream<sup>G6</sup>, base window<sup>G3</sup>, PR conversation<sup>G12</sup>, or agent panel<sup>G2</sup> | source tab's UI buffer | `false` | `false` (`is_source_ui_buffer` detects a source-tab Jpr UI buffer) | Full layout clone instead of duplicating a raw UI buffer into the editor |
| `<C-w>T` on agent panel<sup>G2</sup> or diff sidebar<sup>G5</sup> window | moved agent or sidebar buffer (now gone from source tab) | `true` | skipped | Aborted without cloning; preserves moved window in its own tab |
| `<C-w>T` on an editor file window | moved file buffer | `false` (checked only for agent/sidebar) | `true` | Clones diff sidebar<sup>G5</sup> and overlays around the moved file so it stays inside the review |
| Plugin-initiated `:AvaReview open`, `:AvaReview local`, `agent_direction = "tab"` | any | skipped (`internal_tabnew_depth > 0`) | skipped | Bypassed completely |

Both `handle_tab_leave` and `handle_tab_new_entered` (as well as `open_in_new_tab`) deliberately skip cloning when the source review is still loading (`not source.ready`), because its engine handshake and worktree setup have not completed yet.

```mermaid
%%{init: {'themeVariables': {'fontSize': '14px'}, 'flowchart': {'nodeSpacing': 90, 'rankSpacing': 70}}}%%
stateDiagram-v2
  [*] --> Idle
  Idle --> StagedInLastLeave: TabLeave on ready<br/>review tab<br/>(internal_tabnew_depth == 0)
  StagedInLastLeave --> Idle: TabEnter on<br/>non-pending tab or<br/>TabLeave on plain tab
  StagedInLastLeave --> PinnedByTab: TabNew moves snapshot into<br/>pending_clone_by_tab[new_tab]
  PinnedByTab --> Idle: TabNewEntered pops<br/>snapshot (clones or<br/>aborts on Ctrl-w T)
```

> *The staging slot holds a snapshot only across the narrow window from `TabLeave` to `TabNew`, after which `pending_clone_by_tab[new_tab]` isolates the new tab until `TabNewEntered` consumes it.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **StagedInLastLeave** | `last_leave_snapshot` holds the visual snapshot of the review tab being left. |
> | **PinnedByTab** | `pending_clone_by_tab[new_tab]` holds the snapshot while `last_leave_snapshot` is reset to `nil`. |
> | **internal_tabnew_depth** | Re-entrant counter that stays nonzero during plugin-initiated `:tabnew` calls so cloning is bypassed. |
> | **Ctrl-w T** | Vim shortcut that moves the current window out of its tab into a new tab. |

### 6.2 Why moving the diff sidebar or agent panel with `<C-w>T` and plugin-initiated `:tabnew` calls never trigger review cloning

A re-entrant counter guards plugin-initiated tabs and a source-tab presence check guards `<C-w>T` panel moves, each operating independently. For plugin-initiated tabs (`session/init.lua`, `session/open.lua`, `session/open_local.lua`, `agent/window.lua`, and `clone/init.lua`'s own `open_in_new_tab`), `with_internal_tabnew(fn)` increments `internal_tabnew_depth`, runs `fn` inside `pcall`, decrements the counter on exit, and re-raises any error so a failure inside `fn` never leaves cloning permanently disabled.

When a user moves the agent panel<sup>G2</sup> or diff sidebar<sup>G5</sup> window into its own tab with `<C-w>T`, `handle_tab_new_entered` calls `snapshot.is_window_moved_out(source_tab, target_buf, initial_buf)` twice - once with `snapshot.agent.buf` and once with `snapshot.source_panel_buf` as `target_buf`. If the new tab's `initial_buf` matches `target_buf`, the helper checks whether `target_buf` is still displayed in any window of `source_tab`: `:tab split` leaves the original window open in `source_tab` (returns `false`, proceed to clone), whereas `<C-w>T` removes that window from `source_tab` before `TabNewEntered` fires (returns `true`, abort cloning and leave the moved window alone). Editor file windows are intentionally excluded from `is_window_moved_out` so breaking a code file out with `<C-w>T` opens a cloned review tab around that file instead of detaching it from the review.

### 6.3 Filtering non-editor review windows out of Neovim's `winlayout` tree rebuilds nested editor splits, while cloned full-branch diff and PR conversation views render from cached data

Once the pipeline decides to clone a tab, `clone/snapshot.lua` and `clone/editor.lua` preserve nested editor splits while skipping side windows<sup>G17</sup>. `snapshot.capture_tab_snapshot` reads Neovim's nested `row`/`col`/`leaf` split tree from `vim.fn.winlayout(tab_nr)` and passes it to `filter_winlayout_node`:

**File: `lua/ava-review/session/clone/snapshot.lua`**

```lua {5-7,18-23}
local function filter_winlayout_node(source_session, node, focused_editor_win)
    ...
    local node_type, payload = node[1], node[2]
    if node_type == "leaf" then
        if not vim.api.nvim_win_is_valid(payload) or main_window.is_side(source_session, payload) then
            return nil
        end
        return create_editor_leaf_from_window(source_session, payload, focused_editor_win)
    end
    ...
    local children = {}
    for _, child in ipairs(payload or {}) do
        local kept = filter_winlayout_node(source_session, child, focused_editor_win)
        if kept then
            children[#children + 1] = kept
        end
    end
    if #children == 0 then
        return nil
    end
    if #children == 1 then
        return children[1]
    end
    return { type = node_type, children = children }
end
```

`filter_winlayout_node` strips every window where `main_window.is_side(source_session, win)` is true (diff sidebar<sup>G5</sup>, vertical/horizontal agent panel<sup>G2</sup>, base window<sup>G3</sup>, split-stream left pane<sup>G19</sup>, and floating modals) and collapses single-child `row`/`col` wrappers so an editor-less tab returns `nil` instead of an empty container. Each surviving leaf records its buffer, `winsaveview()`, cursor, dimensions, focus flag, and kind: `"file"` (regular buffer), `"deleted"` (a PR-deleted file displayed in a read-only `ava-review://deleted/...` buffer via `vim.b[buf].ava_review_deleted_path`), `"stream"` (diff stream<sup>G6</sup>), or `"conversation"` (unified Diff summary<sup>G7</sup> and PR conversation<sup>G12</sup> view).

Worked example in split diff mode<sup>G18</sup> when Tab 1 has a diff sidebar<sup>G5</sup> (`w1`), split-diff `[Base README (w2) | README.md (w3, focused)]`, `src/main.lua` (`w4`), and a vertical agent panel<sup>G2</sup> (`w5`):

- **Input (`vim.fn.winlayout`):** `{"row", {{"leaf", w1}, {"row", {{"leaf", w2}, {"leaf", w3}}}, {"leaf", w4}, {"leaf", w5}}}`.
- **Filtered tree:** `w1`, `w2`, and `w5` return `nil` via `is_side`; the inner `row` holding only `w3` collapses to `{type="leaf", kind="file", buf=README.md, is_focused=true}`; the outer `row` keeps `{type="row", children={leaf(README.md), leaf(src/main.lua)}}`.
- **Reconstructed editor in Tab 2:** `create_editor_windows_from_layout` places `README.md` in `initial_win`, opens `src/main.lua` via `split="right"`, applies their saved dimensions, and lets `diff.reconcile` open Tab 2's own `Base README` left of `README.md`. Without collapsing single-child wrappers, rebuilding nested rows would create redundant scratch splits; without stripping `w2`, cloning would duplicate Tab 1's `ava-review://base/...` buffer as an ordinary editor file.

Transient floating modals (such as the `?` cheatsheet or thread popup) are never cloned because `vim.fn.winlayout(tab_nr)` only lists split windows (and `main_window.is_side` also filters floats), while `capture_tab_snapshot` snapshots only the diff sidebar<sup>G5</sup>, filtered editor splits, and any visible in-tab agent panel<sup>G2</sup> (including a floating agent when `agent_direction = "float"`). When the user runs `:tabnew` while focused inside a transient floating modal, `capture_tab_snapshot` replaces the floating `focused_editor_win` with `main_window.find_existing(source_session)` so that editor leaf receives `is_focused = true`, and `get_focus_role_from_window` resolves focus to `"editor"` (falling back to `"panel"` or `"agent"` when no editor is open). If the user was focused in a base window<sup>G3</sup> or split-stream left pane<sup>G19</sup>, `find_focused_editor_win` maps focus back to its paired editor or diff stream<sup>G6</sup> main window.

In the new tab, `editor.setup_cloned_editor` reconstructs the filtered tree with `nvim_open_win(..., { split = "right" | "below" })` and restores per-leaf dimensions and scroll views. For diff stream<sup>G6</sup> and PR conversation<sup>G12</sup> leaves, two caching additions prevent blank loading flashes:

- `lua/ava-review/views/stream/init.lua` caches `{ key, data }` in `core.last_stream` and adds `stream.clone_into_window(session, win, opts)`, which redraws the cached diff stream<sup>G6</sup> immediately into `win` whenever `build_stream_key` (encoding unified/split diff mode<sup>G18</sup>, PR or local commit SHAs, session counts, and each file's diff, viewed, and thread counts) matches `core.last_stream.key`, falling back to an RPC `stream` request only if stale.
- `lua/ava-review/views/conversation/init.lua` adds `opts.win`, `opts.initial_threads`, `opts.restore_view`, and `opts.focus` so a cloned PR conversation<sup>G12</sup> renders the source tab's cached threads and scroll offset synchronously before running a background `threads` refresh.

When the source tab had no editor window (diff sidebar<sup>G5</sup> and agent panel<sup>G2</sup> only), `setup_cloned_editor` returns `should_close_placeholder = true`, and `clone_into_tab` closes Neovim's empty tabnew placeholder window once the diff sidebar or fresh agent panel window exists, leaving zero stray editor windows.

### 6.4 A one-shot width override preserves a manually resized sidebar and vertical agent split when cloning a tab without breaking sidebar toggle (`gP`) defaults

Preserving manual pane resizes across `:tabnew` has to coexist with Ava Review's sidebar toggle contract: closing and reopening the diff sidebar<sup>G5</sup> with `gP` must reset it to `config.panel_width` (`tests/lua/layout_and_panel_toggle_spec.lua`). Immediately after `:tabnew`, `layout.reconcile` runs synchronously once `clone_into_tab` finishes opening the diff sidebar and editor, and again asynchronously when a cloned vertical agent split opens after `prepareAgentLaunch` returns. Without a temporary override, either pass would snap a manually resized diff sidebar (for example width 56) or vertical agent panel<sup>G2</sup> (width 62) back to the configured widths (`config.panel_width`, default 44, and `config.agent_width`, default ~40% of terminal columns).

```mermaid
%%{init: {'layout': 'elk'}}%%
stateDiagram-v2
  [*] --> Armed: clone_into_tab sets<br/>pending_clone_widths<br/>{ panel, agent,<br/>awaiting_agent }
  Armed --> Armed: initial reconcile with<br/>awaiting_agent=true and<br/>agent_win=nil<br/>(applies panel width)
  Armed --> Cleared: reconcile sees<br/>agent_win!=nil<br/>or awaiting_agent=false<br/>(applies pending width(s))
  Armed --> Cleared: panel.toggle, agent.toggle,<br/>or agent spawn error calls<br/>clear_pending_clone_widths
  Cleared --> [*]: future window opens,<br/>closes, or resizes<br/>use config.panel_width<br/>and agent_width
```

> *`pending_clone_widths` stays armed across the async gap between cloning the diff sidebar<sup>G5</sup> and spawning a vertical agent panel<sup>G2</sup>, then clears itself once settled or cancelled.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **pending_clone_widths** | One-shot `{ panel, agent, awaiting_agent }` width override stored on the cloned `TabSession`. |
> | **awaiting_agent** | True while a cloned vertical agent split is still launching asynchronously after `prepareAgentLaunch`. |
> | **agent_win** | Window handle of the tab's visible vertical agent split, or `nil` before it opens. |
> | **clone_into_tab** | Builds the cloned tab's diff sidebar<sup>G5</sup>, editor splits, and fresh agent session<sup>G10</sup> from the captured snapshot. |
> | **clear_pending_clone_widths** | Drops `pending_clone_widths` early so subsequent layout passes revert to `config.panel_width` and `agent_width`. |

During `clone_into_tab`, `panel.open` receives `skip_reconcile = true` so `clone_into_tab` performs a single initial `layout.reconcile(new_session, { force = true })` after the editor and diff sidebar<sup>G5</sup> are both in place. If a vertical agent panel<sup>G2</sup> is still launching (`awaiting_agent = true`), `pending_clone_widths` stays armed until `agent/terminal.lua` opens the vertical agent window and triggers the second `layout.reconcile`, which applies both manual widths and clears `pending_clone_widths = nil`. If `prepareAgentLaunch` or agent spawning fails, or the user presses `gP`/`ga` before the agent finishes spawning, `layout.clear_pending_clone_widths` clears it so default sizing resumes.

## 7. Diff sidebar shortcuts open files, diff summary, or PR conversation in new tabs or splits while keeping split-diff base and file panes adjacent

Reusing the tab-cloning helper from §6, this fourth strand adds split and new-tab open shortcuts to the diff sidebar<sup>G5</sup>. Reviewers previously had only `<CR>` and `o` in the diff sidebar, both of which reused the single main editor window.

### 7.1 Validating PR file paths before splitting and using explicit `"right"` and `"below"` splits prevent empty windows and keep split-diff base panes beside their file

Every diff sidebar<sup>G5</sup> open action routes through `panel.open_under_cursor(session, target_mode)` (`"current"`, `"tab"`, `"vsplit"`, or `"split"`). Directory rows, blank header rows, and the clickable unviewed filter<sup>G22</sup> pill (`filter: [u] all files` / `filter: [u] unviewed only`) are strict no-ops for `<C-t>`, `<C-v>`, and `<C-x>`. For file rows, `open_file_target` validates that the PR's file path is a plain relative path inside the worktree before calling `main_window.open_split` or `clone.open_in_new_tab`:

**File: `lua/ava-review/views/panel/init.lua`**

```lua {3-6,8,12}
local function open_file_target(session, path, target_mode)
    local main_window = require("ava-review.views.main_window")
    local full_path, validation_error = main_window.validate_worktree_path(session, path)
    if not full_path then
        return require("ava-review").error(validation_error)
    end
    if target_mode == "tab" then
        return require("ava-review.session.clone").open_in_new_tab(session, { kind = "file", path = path })
    end
    if target_mode == "vsplit" or target_mode == "split" then
        local direction = target_mode == "vsplit" and "vertical" or "horizontal"
        local split_win = main_window.open_split(session, direction)
        return main_window.edit(session, split_win, path)
    end
    return main_window.edit(session, main_window.find(session), path)
end
```

Validating first ensures a malicious or worktree-escaping path such as `../outside.txt` emits an error toast and creates zero empty split windows or tabs. For `<C-t>`, `clone.open_in_new_tab` mirrors `:tabnew` (copying diff sidebar<sup>G5</sup> width, unviewed filter<sup>G22</sup>, and opening a fresh agent session<sup>G10</sup> when the source tab's agent panel<sup>G2</sup> was visible) while overriding the new tab's editor to show the chosen file, Diff summary<sup>G7</sup>, or PR conversation<sup>G12</sup>.

For `<C-v>` and `<C-x>`, `main_window.open_split(session, direction)` anchors on `main_window.find_existing(session)` (falling back to `main_window.find(session)` when the editor was closed so one main window opens beside the diff sidebar<sup>G5</sup>) and opens the split via `nvim_open_win` with explicit `split = "right"` (for `"vertical"`) or `split = "below"` (for `"horizontal"`). Passing explicit directions instead of `:vsplit`/`:split` is required because when a user has `vim.o.splitright = false` in split diff mode<sup>G18</sup> (`[Base A | File A]`), a default `:vsplit` anchored on `File A` would open to the left of `File A` and wedge `File B` between `Base A` and `File A`. Explicit `"right"` places `[Base A | File A | Base B | File B]` in strict left-to-right column order, and explicit `"below"` keeps horizontal splits consistently underneath the active editor pane even when `vim.o.splitbelow = false`.

### 7.2 Tracking the most recently focused editor pane and mapping `gv` (toggle viewed) from split-diff base windows back to their file pane keeps multi-split editing predictable

Once a tab can hold multiple editor splits, opening a file with `<CR>` in the diff sidebar<sup>G5</sup> and toggling the current file's viewed state with `gv` (`toggle_viewed_current`) need a well-defined target editor window:

- `lua/ava-review/views/layout.lua` attaches a `WinEnter` autocmd that calls `main_window.track_last_editor_window(session, win)`. Because `track_last_editor_window` ignores side windows<sup>G17</sup> (diff sidebar<sup>G5</sup>, agent panel<sup>G2</sup>, base window<sup>G3</sup>, split-stream left pane<sup>G19</sup>) and floating modals, `main_window.find_existing` always targets the last real editor pane the user visited rather than jumping arbitrarily to the leftmost split.
- When a user presses `gv` inside an editor pane (or inside a split-diff read-only base window<sup>G3</sup>), `find_editor_win_for_viewed` in `lua/ava-review/session/commands.lua` maps any `base_win` back to its paired `editor_win` in `session.diff.splits` and passes `target_win` to `panel.advance_after_viewed`, so marking a file viewed advances that pane to the next unviewed file without disturbing sibling splits.

All three shortcuts are configurable under `config.keys` (`panel_open_tab = "<C-t>"`, `panel_open_vsplit = "<C-v>"`, `panel_open_split = "<C-x>"`), support `false` to disable, and render dynamically in the `?` / `:AvaReview keys` cheatsheet under **PR Sidebar Panel**.

## 8. Interface changes

Capture note: `ava-review.nvim` is a headless terminal Neovim plugin with no web server or browser GUI available in this environment, so user-visible layout changes are shown as ASCII wireframes below.

### 8.1 Cloned tabs after `:tabnew` or `<C-t>` share sidebar state while isolating files, widths, and coding-agent sessions

```text
+-----------------------------------------------------------------------------------------+
| Tab 1: PR #7                             | Tab 2: PR #7 (cloned, independent)           |
+------------------------------------------+----------------------------------------------+
| [Diff sidebar w=56]   | README  | Agent1 | [Diff sidebar w=56]   | main.lua    | Agent2 |
| filter: [u] all files | + added | (UUID  | filter: [u] all files | + added     | (fresh |
| Diff summary          | [badge] |  U_1)  | Diff summary          |             |  UUID  |
| Conversation          |         |        | Conversation          |             |  U_2)  |
| ✓ README.md           |         |        | ✓ README.md           |             |        |
|   src/main.lua        |         |        |   src/main.lua        |             |        |
+------------------------------------------+----------------------------------------------+
  Synced across tabs: viewed marks (✓), collapsed folders, comments/thread badges.
  Tab-local: open files, splits, sidebar width, unviewed filter pill, agent session.
```

### 8.2 Split-diff base and file panes stay adjacent after sidebar `<C-v>` with `nosplitright`

```text
+---------------+------------+-----------+------------+-------------+
| Diff sidebar  | Base A     | File A    | Base B     | File B      |
| (panel.win)   | (ava_review_side) | (editor)  | (ava_review_side) | (new vsplit)|
+---------------+------------+-----------+------------+-------------+

+---------------+-------------------+----------------+--------------+
| Diff sidebar  | stream/base       | stream (main)  | Conversation |
| (panel.win)   | (ava_review_side, bound) | (editor)       | (new vsplit) |
+---------------+-------------------+----------------+--------------+
  Keys in sidebar: <C-t> new review tab | <C-v> split right | <C-x> split below.
  panel.win and ava_review_side windows are skipped when placing or tracking editor splits.
  Base windows and split-stream left panes stay paired beside their main editor pane.
```

### 8.3 The PR Sidebar Panel section in `?` / `:AvaReview keys` lists the configurable tab and split shortcuts

```text
PR Sidebar Panel
  <CR> / o            Open file, diff summary, or PR conversation (<CR> toggles dir)
  <C-t>               Open file, diff summary, or PR conversation in a new review tab
  <C-v>               Open file, diff summary, or PR conversation in a vertical split
  <C-x>               Open file, diff summary, or PR conversation in a horizontal split
```

Setting `panel_open_tab`, `panel_open_vsplit`, or `panel_open_split` to another key or `false` in `setup({ keys = { ... } })` updates the diff sidebar<sup>G5</sup> keymaps and cheatsheet entries dynamically (showing `(disabled)` in muted highlight when disabled).

## 9. Decisions

- **Each tab's session table forwards review-wide fields to one shared core table via a Lua metatable, rather than rewriting every view module to take separate review and tab arguments.** The alternative of passing both tables explicitly would touch nearly every Lua module and break existing plain-table unit test doubles; the proxy keeps the `(session)` contract stable while keeping tab-local fields isolated. Revisit if strict LuaLS type annotations on `TabSession` later become a priority and metatable proxies obstruct static checking.
- **The Rust engine allocates new per-tab coding-agent session UUIDs via an optional `fresh` flag on `prepareAgentLaunch` (JSON-RPC protocol v14<sup>G14</sup>), rather than generating UUIDs in Lua or adding a second RPC method.** Generating UUIDs client-side would split RFC 4122 v4 generation and `next_local_id` counter monotonicity across two languages, while a second RPC method would duplicate `AgentLaunchPlan` marshaling. Revisit if the engine later tracks a list of all active per-tab agent sessions persistently across Neovim restarts.
- **`:AvaReview close` closes only the current tab and shuts down the shared engine when the last tab of that review closes, rather than closing every tab of the review at once.** Reviewers using multiple tabs to cross-reference files expect closing one tab to behave like closing one view without discarding sibling work. Revisit by adding an opt-in `:AvaReview close --all` command if users ask for bulk teardown.
- **The left diff sidebar's<sup>G5</sup> `u` unviewed filter<sup>G22</sup> (hiding already-viewed files) is tab-local (inherited when a tab is cloned, then independent) rather than synced across tabs.** Keeping `panel_hide_viewed` tab-local lets a reviewer keep one tab filtered to remaining unviewed files while using a second tab to inspect already-viewed context. Revisit by moving `panel_hide_viewed` into `SHARED_CORE_KEYS` (removing its `rawset` in `create_tab_session`) and redrawing every sibling panel in `toggle_unviewed_filter` if users prefer global filter sync.
- **A cloned tab preserves manually resized sidebar and vertical agent widths with a one-shot override that clears once the new tab finishes opening or the user toggles the sidebar (`gP`) or agent (`ga`), rather than persisting manual widths across future toggles.** Existing contract tests require closing and reopening the diff sidebar<sup>G5</sup> (`gP`) to restore `config.panel_width`; one-shot overrides honor manual widths during `:tabnew`/`<C-t>` without violating that contract. Revisit if Jpr switches globally to remembering manually resized panel widths across toggles.
- **Opening a file, Diff summary<sup>G7</sup>, or PR conversation<sup>G12</sup> in a split from the diff sidebar<sup>G5</sup> (`<C-v>` / `<C-x>`) always splits `"right"` or `"below"` via `main_window.open_split`, instead of following Neovim's `splitright` and `splitbelow` options.** Following `nosplitright` in split diff mode<sup>G18</sup> would open new files to the left of the active file window, wedging them between the file and its read-only base window<sup>G3</sup>. Revisit only if split-diff base and file panes are moved into a dedicated container abstraction.

## 10. Deliberately not handled

- **Cross-restart persistence of cloned tabs' coding-agent sessions:** Only the primary agent session<sup>G13</sup> ID is saved in `session.json`; fresh agent sessions<sup>G10</sup> spawned in cloned tabs live for the lifetime of that tab and are not resumed after Neovim restarts.
- **Syncing cursor positions, active buffers, or manual window resizes across tabs:** Tabs navigate and resize independently after creation.
- **Cloning transient floating modals:** Running `:tabnew` while focused in the `?` cheatsheet, thread popup, compose box, or submit modal falls back to focusing the editor (or diff sidebar<sup>G5</sup>) rather than duplicating ephemeral floats.
- **Cloning a previous review tab when running `:tabnew` from a non-review tab:** `:tabnew` only clones when executed while inside an active, ready review tab.

## 11. Open questions

1. Should `:AvaReview close` eventually accept an optional `--all` flag (or companion palette command) to close every sibling tab<sup>G16</sup> of the current review in one step?
2. When `:tabnew <file>` is run while focused inside a review's coding-agent terminal<sup>G2</sup>, the new tab focuses the newly opened `<file>` and leaves the cloned fresh agent session<sup>G10</sup> unfocused in the background split; confirm that matches your expectation compared to focusing the cloned agent panel.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Rebuild the release `ava-review` binary so Neovim speaks protocol v14<sup>G14</sup> with this branch:

   ```sh
   cargo build --release -p ava-review
   ```

2. Run the full Rust and headless Neovim Lua test suite and confirm every check exits 0:

   ```sh
   just check
   ```

3. Open Neovim inside a git worktree with an open pull request (or local changes) and start a review:

   > :AvaReview local

4. Open a changed file from the left diff sidebar<sup>G5</sup> (`<CR>`), return focus to the diff sidebar, widen it (`:vertical resize 54`), press `u` to turn on the unviewed filter<sup>G22</sup>, and press `ga` to open the agent panel<sup>G2</sup>.
5. Run `:tabnew` from the editor window, then again from the diff sidebar<sup>G5</sup>, and again from the agent panel<sup>G2</sup>:
   - **Before this change:** `:tabnew` opened an empty plain Neovim tab with no diff sidebar<sup>G5</sup>, no diff overlays<sup>G4</sup>, and no review session.
   - **Now:** each new tab opens the diff sidebar<sup>G5</sup> at width 54 with the unviewed filter<sup>G22</sup> inherited, duplicates the editor layout, and opens the agent panel<sup>G2</sup> in a separate fresh agent session<sup>G10</sup>.
6. In Tab 2, open a different file and resize the diff sidebar<sup>G5</sup> narrower; confirm Tab 1's active file and sidebar width remain unchanged.
7. In Tab 1, press `v` on a file in the diff sidebar<sup>G5</sup> to toggle its viewed mark<sup>G23</sup>, press `h` on a directory to collapse it, and add a comment with `gc` (`<C-s>` to save; press `<C-g>` first in a PR review to make it local); confirm Tab 2's sidebar counts, collapsed directory, and file thread counts update immediately without changing Tab 2's open file (and if Tab 2 also opens that file, the inline thread badge<sup>G20</sup> appears there too).
8. Close Tab 1 with `:AvaReview close` and confirm Tab 2 stays open and `:AvaReview sync` still works; then run `:AvaReview close` in each remaining review tab and confirm the engine process exits when the last review tab closes.
9. Reopen `:AvaReview local`, switch to split diff mode<sup>G18</sup> (`:AvaReview toggle split`), force reverse split defaults (`:set nosplitright nosplitbelow`), focus the diff sidebar<sup>G5</sup>, and verify:
   - Pressing `<C-t>` on a file, **Diff summary<sup>G7</sup>**, and **Conversation** (or **Local Notes** in an unlinked local review) opens a cloned review tab showing that target.
   - Pressing `<CR>` on a first file (`File A`) and then `<C-v>` on a second file (`File B`) opens `[Base A | File A | Base B | File B]` without wedging between `Base A` and `File A`.
   - Pressing `<C-x>` opens a horizontal split below the active editor window.
   - Pressing `<C-t>`, `<C-v>`, or `<C-x>` on a directory row does nothing.
10. Press `?` in the diff sidebar<sup>G5</sup> and confirm `<C-t>`, `<C-v>`, and `<C-x>` appear under **PR Sidebar Panel**.
11. To verify edge cases that are hard to trigger manually (protocol v14<sup>G14</sup> fresh UUID isolation, `BufWritePost` firing once per core, `<C-w>T` agent window moves, and worktree-escaping path rejection), run each dedicated test command and confirm each exits 0 with all matching tests passing:

    ```sh
    cargo test -p review-core prepare_agent_launch_fresh
    ```

    ```sh
    cargo test -p review-rpc prepare_agent_launch_fresh
    ```

    ```sh
    ./scripts/test-lua.sh
    ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Agent launch plan | The engine response (`AgentLaunchPlan`, returned by `prepareAgentLaunch`) that tells Neovim how to start Claude or Codex for a tab: the agent kind, its session UUID, whether to resume an existing conversation, the engine's Unix socket path, and its CLI profile. |
| **G2** Agent panel (coding-agent terminal) | The interactive Claude or Codex terminal opened inside a review tab (`ga` or `:AvaReview agent`) as a vertical split, horizontal split, float, or separate tab. It communicates with the shared `ava-review serve` engine over the engine's Unix socket (`AVA_REVIEW_SOCKET`). |
| **G3** Base window (base pane) | The read-only Neovim window (`ava-review://base/<buf_key>/<path>`) opened to the left of an editable file in split diff mode<sup>G18</sup> to show the pull request's base-commit text. Each tab creates its own base window, marked `ava_review_side` so editor splits never reuse it. |
| **G4** Diff overlay | Inline buffer highlights (`ava-review-diff` extmarks<sup>G8</sup>) and virtual removed lines drawn directly onto an edited file buffer in unified diff mode<sup>G21</sup>, so the reviewer sees additions, word changes, and deletions without opening a second pane. |
| **G5** Diff sidebar | The left-hand tree panel (`ava-review://panel/<buf_key>`, toggled with `gP`) listing the pull request header, review progress bar, unviewed filter<sup>G22</sup> pill, Diff summary<sup>G7</sup> and PR conversation<sup>G12</sup> rows, and changed files and directories. |
| **G6** Diff stream | The full-branch diff view (`ava-review://stream/<buf_key>`, opened with `:AvaReview stream` or `gF`) that renders every changed file's hunks and comments in one scrolling buffer (unified diff mode<sup>G21</sup>) or two scroll-bound buffers (split diff mode<sup>G18</sup>). |
| **G7** Diff summary | The top navigation row in the diff sidebar<sup>G5</sup> (`📄 Diff summary`) that opens the unified `ava-review://conversation/<buf_key>` buffer scrolled to line 1, showing the pull request overview above the PR conversation<sup>G12</sup> section. |
| **G8** Extmark | A Neovim extended mark attached to a buffer line or range that moves automatically as buffer text is edited. Jpr uses buffer-scoped extmarks for diff overlays<sup>G4</sup> (`ava-review-diff`), thread badges<sup>G20</sup> (`ava-review-threads`), and local comment anchor<sup>G11</sup> tracking (`ava-review-local-anchors`). |
| **G9** Focus role | Which kind of window had keyboard focus in the source tab when the user ran `:tabnew` (editor pane, diff sidebar<sup>G5</sup>, or agent panel<sup>G2</sup>), recorded on `TabLeave` so the cloned tab restores focus to the matching surface. |
| **G10** Fresh agent session | A one-off coding-agent conversation launched in a cloned tab via `prepareAgentLaunch` with `fresh = true`, receiving a newly allocated UUID (`is_resume = false`) without overwriting the review's saved session ID in `session.json`. |
| **G11** Local comment anchor | The file path and line range where a local-only review comment is attached. While the reviewer edits a file, Neovim's `ava-review-local-anchors` extmarks<sup>G8</sup> track line shifts and send the updated line numbers to the engine on save via `updateLocalAnchors`. |
| **G12** PR conversation | The review discussion view (`ava-review://conversation/<buf_key>`, opened from the `💬 Conversation` or `💬 Local Notes` sidebar row or `:AvaReview conversation`) showing top-level PR comments and threads below the Diff summary<sup>G7</sup> section. |
| **G13** Primary agent session | The single resumable coding-agent session ID and kind persisted in `session.json` for a review, used by the review's original tab and restored when reopening the review across Neovim restarts. |
| **G14** Protocol v14 | Version 14 of the JSON-RPC protocol (`PROTOCOL_VERSION = 14`) checked at handshake between Neovim and `ava-review serve`, bumped from version 13 to add the optional `fresh` boolean parameter on `prepareAgentLaunch`. |
| **G15** Read-only mode | The crash-fallback state (`is_read_only = true`) entered across all sibling tabs<sup>G16</sup> after a second engine crash, failed respawn, or failed restart handshake, keeping open tabs and cached views visible while blocking engine requests and review mutations. |
| **G16** Sibling tab | Another Neovim tab attached to the same review (`ReviewCore`) and `ava-review serve` engine process, sharing synced PR data and comments while keeping its own open files, editor splits, unviewed filter<sup>G22</sup>, and agent panel<sup>G2</sup>. |
| **G17** Side window | A non-editor review UI window (diff sidebar<sup>G5</sup>, coding-agent split, base window<sup>G3</sup>, split-stream left pane<sup>G19</sup>, or floating modal), identified by `main_window.is_side` (matching `session.panel.win`, the `ava_review_side` window variable, or a floating window's `relative` config) so editor opens, splits, and focus tracking skip it. |
| **G18** Split diff mode | The side-by-side diff display mode (`:AvaReview toggle`) that opens a read-only `ava-review://base/...` base window<sup>G3</sup> to the left of each changed file buffer and enables Neovim's native diff mode in both panes. |
| **G19** Split-stream left pane | The read-only left half (`ava-review://stream/<buf_key>/base`, marked `ava_review_side`) opened beside the main diff stream<sup>G6</sup> buffer in split diff mode<sup>G18</sup>, scroll-bound and cursor-bound to display base-commit lines alongside head lines. |
| **G20** Thread badge (comment badge) | Inline buffer signs and virtual-text indicators (`ava-review-threads` extmarks<sup>G8</sup>) drawn on lines that carry GitHub or local review comment threads. |
| **G21** Unified diff mode | The single-pane diff display mode (`:AvaReview toggle`, default) that draws added-line tints, word highlights, and virtual removed lines directly on the editable file buffer with extmarks<sup>G8</sup> instead of opening a base window<sup>G3</sup>. |
| **G22** Unviewed filter | A tab-local diff sidebar<sup>G5</sup> filter (`panel_hide_viewed`, toggled with `u` or by clicking the `filter: [u] all files` / `filter: [u] unviewed only` header line) that hides files already marked viewed and directories whose files are all viewed. |
| **G23** Viewed mark | The reviewed state (`VIEWED`, `UNVIEWED`, or `DISMISSED`) tracked per changed file in the diff sidebar<sup>G5</sup> (`v` or `gv`) and synced with GitHub's pull request "Viewed" state across all sibling tabs<sup>G16</sup>. |

</small>
