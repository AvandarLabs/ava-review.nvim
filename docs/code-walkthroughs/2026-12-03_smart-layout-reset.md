# Smart Review Layout Reset

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>21</td><td>Insertions (+)</td><td>814</td></tr>
> <tr><td>Added</td><td>2</td><td>Deletions (-)</td><td>250</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+564</td></tr>
> </table>

</small>

## 1. Purpose

Neovim's `<C-w>=` equalizes every split in a tab, which broke `ava-review.nvim` review tabs<sup>G9</sup> after manual drags. Because `ava-review.nvim` locks side panes<sup>G10</sup> with `winfixwidth` (and `winfixheight` on bottom agent splits), `<C-w>=` left widened side panes stuck at dragged sizes, or resized unpinned panes to editor width instead of configured defaults. Reviewers also lacked a command to restore open panel proportions and expand a vertical coding-agent split<sup>G2</sup> when no editor window<sup>G5</sup> is open.

This change:

- Restores open diff sidebar<sup>G4</sup> and coding-agent split<sup>G2</sup> sizes, expands vertical agents when no editor is open, and equalizes middle editor splits<sup>G5</sup> (§4).
- Binds `<C-w>=` in review tabs<sup>G9</sup>, lists it in the cheatsheet<sup>G1</sup>, leaves other tabs native, and adds `:AvaReview reset-layout` to the Command Palette<sup>G3</sup> (§5).

## 2. Background technical context

```text
plugin/
└── jpr.lua            (changed)
lua/ava-review/
├── init.lua           (changed)
├── keymaps.lua        (changed)
├── agent/
│   └── window.lua     (changed)
├── commands/          (changed)
├── session/           (changed)
└── views/
    ├── layout.lua     (changed)
    └── panel/
```

<small>

| Unit | What it is |
| --- | --- |
| `plugin/ava-review.lua` | Startup script registering `:AvaReview`, `<Plug>(ava-review-*)`, and default global keys before `init.lua` loads. |
| `init.lua` | Main module holding `M.defaults.keys`, `panel_width`, `agent_width`, and `M.config`; invokes `keymaps.lua`. |
| `keymaps.lua` | Installs `ava-review.config.keys` globally on `setup()` and on review buffers, skipping `false` entries. |
| `agent/window.lua` | Opens and tags coding-agent splits<sup>G2</sup> (`ava_review_agent_vertical`, `ava_review_agent_horizontal`) and computes split sizes. |
| `commands/` | Catalog of 20 `:AvaReview` specs (`schema/`) and dispatcher (`dispatch.lua`) routing actions to `session/`. |
| `session/` | Tracks one review per tab (`session.tab`, `[read-only]` mode), attaches `layout.lua`, exposes `reset_layout_current`. |
| `views/layout.lua` | Tab layout manager maintaining side widths on window events (`reconcile`) and resetting layouts (`reset`). |
| `views/panel/` | Collapsible left PR file-tree sidebar<sup>G4</sup> (`gP`); `render()` wraps header lines to the current sidebar width. |

</small>

## 3. Shape of the solution

This change connects two pieces into one end-to-end flow: a global Normal-mode mapping and command (`<C-w>=` and `:AvaReview reset-layout`) that route active review tabs<sup>G9</sup> without affecting non-review tabs, and `layout.reset` inside `ava-review.views.layout`, which computes side-pane targets for the tab's currently visible pane combination (topology<sup>G12</sup>) using `compute_layout_widths` and delegates remaining split equalization to Neovim's `:wincmd =`.

```mermaid
%%{init: {'themeVariables': {'fontSize': '20px'}, 'flowchart': {'wrappingWidth': 460, 'rankSpacing': 24, 'nodeSpacing': 26}}}%%
flowchart TD
    Trigger["User presses &lt;C-w&gt;=<br/>in Normal mode"] --> CheckTab{"Active jpr review<br/>session in current tab?"}
    CheckTab -- "No (non-review tab)" --> Native["Return literal &lt;C-w&gt;= with remap=false<br/>(runs native Neovim equalize)"]
    CheckTab -- "Yes (review tab)" --> Action["Dispatch action('reset_layout')"]
    Plug["User triggers<br/>&lt;Plug&gt;(jpr-reset-layout)"] --> Action
    Action --> SessionReset["Call session.reset_layout_current()<br/>-> layout.reset(session)"]
    Palette["User runs :AvaReview reset-layout<br/>(command or Command Palette)"] --> SessionReset
    SessionReset --> Classify["Classify tiled windows in the review tab<br/>(diff sidebar, vertical agent,<br/>horizontal agent, editor splits)"]
    Classify --> SideDims["Apply target side sizes and winfixwidth/winfixheight locks<br/>(or unfix an expanding vertical agent<br/>or solo side pane)"]
    SideDims --> Equalize["Run Neovim :wincmd = in the review tab<br/>(equalizes editor splits or expands unfixed agent)"]
    Equalize --> Refit["Re-render diff sidebar header<br/>if sidebar width changed"]
```

> *In a review tab<sup>G9</sup>, `<C-w>=` and `:AvaReview reset-layout` converge on `layout.reset`, which configures side-pane sizes and pin locks for the open panels (or unpins a coding-agent split<sup>G2</sup> so it expands when no editor is open) before Neovim's `:wincmd =` equalizes remaining splits; in non-review tabs, `<C-w>=` passes straight through to native Neovim.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **`<Plug>(ava-review-reset-layout)`** | Remappable internal Neovim keymap target defined in `plugin/ava-review.lua`. |
> | **`action('reset_layout')`** | Dispatcher entry point in `lua/ava-review/commands/dispatch.lua` that routes the reset to the active tab's session. |
> | **`session.reset_layout_current()`** | Current-tab session handler in `lua/ava-review/session/` that invokes `layout.reset(session)`. |
> | **`layout.reset(session)`** | Tab layout reset routine in `lua/ava-review/views/layout.lua` that sizes side panes<sup>G10</sup> and triggers equalization. |
> | **`winfixwidth` / `winfixheight`** | Window-local Neovim options that prevent `:wincmd =` from resizing pinned side panes<sup>G10</sup>. |
> | **`:wincmd =` / `remap=false`** | Built-in Neovim window-equalize command and non-recursive flag that runs literal `<C-w>=` natively outside review tabs<sup>G9</sup>. |

Section 4 defines the window classification, sizing math, and `layout.reset` sequence inside `lua/ava-review/views/layout.lua` and `lua/ava-review/agent/window.lua` first, because Section 5's `<C-w>=` mapping and `:AvaReview reset-layout` command dispatch into that reset routine, alongside the startup-order guard, cheatsheet<sup>G1</sup> row, and shortcut-convention validator that expose and test them.

## 4. Resetting a review tab sets sidebar and coding-agent dimensions for the open windows before Neovim equalizes editors

This section covers the layout-engine strand and explains how `layout.reset` configures side-pane dimensions and pin flags across the five vertical layout cases (all three panes, sidebar<sup>G4</sup> plus vertical agent, editors plus vertical agent, sidebar plus editors, or editors alone / a single window) as well as bottom horizontal coding-agent splits<sup>G2</sup> without re-implementing Neovim's split equalizer.

### 4.1 Horizontal agent splits carry a window tag and clamp height on short terminals

Before `layout.reset` can size vertical and horizontal coding-agent splits<sup>G2</sup> differently, split creation must tag horizontal splits and share its height formula. In `lua/ava-review/agent/window.lua`, horizontal splits now receive the window-local variable `vim.w[win].ava_review_agent_horizontal = true` (mirroring `ava_review_agent_vertical` on vertical splits), and `M.get_horizontal_height(total_lines)` is extracted as a pure helper shared by split creation and layout reset.

**File: `lua/ava-review/agent/window.lua`**

```lua {3-5}
function M.get_horizontal_height(total_lines)
    local lines = (type(total_lines) == "number" and total_lines > 0) and total_lines or vim.o.lines
    local max_height = math.max(5, lines - 6)
    local target_height = math.max(15, math.floor(lines * 0.3))
    return math.min(target_height, max_height)
end
```

Computing `math.max(15, math.floor(lines * 0.3))` without an upper bound can consume almost the entire height of a short terminal. Clamping against `math.max(5, lines - 6)` preserves normal terminal heights (`50` lines -> `15` rows; `80` lines -> `24` rows) while shrinking safely on short terminals (`18` lines -> `12` rows; `9` lines -> `5` rows) so adjacent windows stay visible.

### 4.2 Classifying tiled windows excludes floats and keeps horizontal agents distinct from editors

Once horizontal coding-agent splits<sup>G2</sup> carry their own window tag (§4.1), `layout.reset` inspects every non-floating window in `session.tab` via `M.classify_tab_windows(session)` to identify which roles are open. It assigns at most one `panel_win` (matching `session.panel.win` and `session.panel.buf`), one vertical `agent_win` (showing `session.agent.buf` with `ava_review_agent_vertical`), and one `horizontal_agent_win` (showing `session.agent.buf` with `ava_review_agent_horizontal`), and sets `has_editor = true` for any remaining tiled window. Matching `horizontal_agent_win` in its own branch prevents a bottom coding-agent split from setting `has_editor = true` when no editor window<sup>G5</sup> is open; otherwise `compute_layout_widths` would treat that case as "sidebar<sup>G4</sup> plus editor" and pin the diff sidebar narrow above a full-width bottom split.

Although side-by-side split diff<sup>G11</sup> base panes (`base_win` in `lua/ava-review/views/diff/init.lua` and `left_win` in `lua/ava-review/views/stream/init.lua`) carry `ava_review_side = true` so `main_window` skips them when placing opened files, they have no `winfixwidth` lock and do not match `panel_win`, `agent_win`, or `horizontal_agent_win`. `classify_tab_windows` therefore counts both halves of a split diff as editor windows, so Neovim equalizes them 50/50 between any restored diff sidebar<sup>G4</sup> and vertical coding-agent split<sup>G2</sup>.

### 4.3 `layout.reset` sets side-pane targets and window locks, runs `:wincmd =`, and re-fits the sidebar header

Using the classified windows from §4.2, `layout.reset(session)` in `lua/ava-review/views/layout.lua` forces side-pane sizing regardless of cached topology<sup>G12</sup> and delegates editor equalization to Neovim's `:wincmd =`. Automatic reconciliation<sup>G8</sup> (`layout.reconcile`, driven by tab-scoped `WinNew`, `WinClosed`, `BufWinEnter`, and `VimResized` autocmds) skips resizing whenever `session.layout_topology_key` (encoding the open panel/agent window IDs, `has_editor`, and terminal column count) still matches the last topology so manual drags persist. `layout.reset(session)` bypasses that short-circuit and runs inside `run_guarded_reconcile`, which sets `session.layout_reconciling = true` to suppress re-entrant `layout.reconcile` or `layout.reset` calls while mutating windows and clears it via `pcall` even on error so future automatic reconciles cannot wedge.

**File: `lua/ava-review/views/layout.lua`**

```lua {10-14,17-19}
function M.reset(session)
    ...
    local info = M.classify_tab_windows(session)
    local previous_panel_width = (info.panel_win and vim.api.nvim_win_is_valid(info.panel_win))
        and vim.api.nvim_win_get_width(info.panel_win)
        or nil
    session.layout_topology_key = info.topology_key
    local plan = create_layout_plan_from_info(info)
    run_guarded_reconcile(session, function()
        apply_layout_plan(info, plan)
        apply_horizontal_agent_height(info)
        if vim.api.nvim_get_current_tabpage() == session.tab then
            pcall(vim.cmd, "wincmd =")
        end
    end)
    if info.panel_win and vim.api.nvim_win_is_valid(info.panel_win) then
        if previous_panel_width ~= vim.api.nvim_win_get_width(info.panel_win) then
            require("ava-review.views.panel").render(session, session.view or {})
        end
    end
    return true
end
```

The highlighted steps control what Neovim's `:wincmd =` does and refresh the sidebar<sup>G4</sup> afterward:

1. `apply_layout_plan(info, plan)` applies the vertical plan from `compute_layout_widths`: whenever an editor window<sup>G5</sup> is open, present side panes<sup>G10</sup> receive their clamped `panel_width` or `agent_width` with `winfixwidth = true`; when only the diff sidebar<sup>G4</sup> and vertical coding-agent split<sup>G2</sup> are open, the sidebar stays pinned at `panel_width` while the vertical agent receives `agent_width = nil` and `winfixwidth = false` so it can expand. It clears `winfixwidth = false` on unfixed panes first, applies target widths next, and locks `winfixwidth = true` last so Neovim preserves the restored sizes during step 3.
2. `apply_horizontal_agent_height(info)` restores `horizontal_agent_win` to `get_horizontal_height(vim.o.lines)` with `winfixheight = true` whenever another tiled window is open, or clears `winfixheight = false` when the horizontal agent is the sole tiled window.
3. `pcall(vim.cmd, "wincmd =")` runs only when `session.tab` is the current tabpage. Because pinned side panes<sup>G10</sup> already hold `winfixwidth` and `winfixheight`, Neovim preserves their restored sizes while equalizing all middle editor splits<sup>G5</sup> (widths and heights) or expanding an unfixed vertical agent across the editor slot, and still targets the tab's tiled windows even when focus sits inside a floating window such as a thread popup.
4. Comparing `previous_panel_width` against the post-reset panel width triggers `panel.render` only when the sidebar<sup>G4</sup> width changed, re-fitting wrapped PR title and branch header lines to the restored column count.

Five worked examples on a 180-column terminal (example configuration `panel_width = 40`, `agent_width = 50`; plugin defaults are `44` and `~40%` of columns with a `60`-column target floor clamped on narrow terminals; vertical separators occupy 1 column between adjacent panes) show how the same code adapts to each multi-window vertical topology<sup>G12</sup>:

| Visible panels before `<C-w>=` | `compute_layout_widths` plan | Result after `layout.reset` |
| --- | --- | --- |
| Sidebar<sup>G4</sup> (`70`), Editor 1 (`15`), Editor 2 (`12`), Vertical Agent (`80`) | `panel_width = 40` (`fix = true`), `agent_width = 50` (`fix = true`) | Sidebar<sup>G4</sup> `40`, Editor 1 `44`, Editor 2 `43`, Agent `50` |
| Sidebar<sup>G4</sup> (`100`), Vertical Agent (`79`), no Editor | `panel_width = 40` (`fix = true`), `agent_width = nil` (`fix = false`) | Sidebar<sup>G4</sup> `40`, Agent `139` (fills full editor width) |
| Editor 1 (`20`), Editor 2 (`68`), Vertical Agent (`90`), no Sidebar<sup>G4</sup> | `panel_width = nil`, `agent_width = 50` (`fix = true`) | Editor 1 `64`, Editor 2 `64`, Agent `50` |
| Sidebar<sup>G4</sup> (`80`), Editor 1 (`20`), Editor 2 (`78`), no Agent | `panel_width = 40` (`fix = true`), `agent_width = nil` | Sidebar<sup>G4</sup> `40`, Editor 1 `69`, Editor 2 `69` |
| Editor 1 (`20`), Editor 2 (`159`), no Sidebar<sup>G4</sup>, no Agent | `panel_width = nil`, `agent_width = nil` | Editor 1 `90`, Editor 2 `89` |

## 5. Global `<C-w>=` and `:AvaReview reset-layout` trigger layout reset only in review tabs while preserving user overrides and startup order

Now that `layout.reset` handles the window geometry (§4), this section covers the keymap and command-surface strand: how `<C-w>=` and `:AvaReview reset-layout` reach `layout.reset` from any window in a review tab<sup>G9</sup> without breaking non-review tabs, custom user mappings, or early `setup()` calls in a user's `init.lua`.

### 5.1 Non-recursive Normal-mode expression mapping routes `<C-w>=` in review tabs and passes through elsewhere

To intercept `<C-w>=` from every window in a review tab<sup>G9</sup> while leaving other tabs untouched, both `plugin/ava-review.lua` (at startup) and `lua/ava-review/keymaps.lua` (`bind_reset_layout_key`, called by `setup()`) install `keys.reset_layout` (default `"<C-w>="`) in Normal mode (`"n"`) as an expression mapping (`expr = true`, which evaluates a Lua function on each keypress to choose the key sequence to run), leaving Terminal-mode `<C-w>` untouched for coding-agent shells.

**File: `lua/ava-review/keymaps.lua`**

```lua {1,3,7-9,15-27}
local RESET_LAYOUT_DESC = "Reset Ava Review layout or equalize windows"
...
local bound_reset_layout_key = "<C-w>="
...
local function bind_reset_layout_key(config)
    if type(bound_reset_layout_key) == "string" and bound_reset_layout_key ~= "" then
        local existing = vim.fn.maparg(bound_reset_layout_key, "n", false, true)
        if existing and existing.desc == RESET_LAYOUT_DESC then
            pcall(vim.keymap.del, "n", bound_reset_layout_key)
        end
    end
    bound_reset_layout_key = nil
    local reset_key = config.keys and config.keys.reset_layout
    if type(reset_key) == "string" and reset_key ~= "" then
        vim.keymap.set("n", reset_key, function()
            local session_module = package.loaded["ava-review.session"]
            if session_module and session_module.current() ~= nil then
                return "<Cmd>lua require('ava-review').action('reset_layout')<CR>"
            end
            return "<C-w>="
        end, {
            expr = true,
            remap = false,
            silent = true,
            desc = RESET_LAYOUT_DESC,
        })
        bound_reset_layout_key = reset_key
    end
end
```

Using `expr = true` with `remap = false` solves two problems at once:

- **Tabs without a review session run native window equalization without infinite recursion:** Returning `"<C-w>="` with `remap = false` executes Neovim's built-in `:wincmd =` directly instead of re-entering the `<C-w>=` mapping. Checking `package.loaded["ava-review.session"]` avoids eagerly loading session modules when the user presses `<C-w>=` in unrelated tabs, and returning `"<C-w>="` even when `keys.reset_layout` is remapped (for example to `"g="`) lets the remapped key equalize non-review tabs<sup>G9</sup> directly instead of executing that remapped key's native behavior.
- **Uninstalling or remapping the default `<C-w>=` leaves user mappings untouched:** Because `plugin/ava-review.lua` tags its startup `<C-w>=` binding with the exact same `RESET_LAYOUT_DESC` string and `keymaps.lua` initializes `bound_reset_layout_key = "<C-w>="`, calling `setup({ keys = { reset_layout = false } })` or remapping to `"g="` removes only the plugin-owned default and leaves any pre-existing user `<C-w>=` mapping intact (`existing.desc ~= RESET_LAYOUT_DESC`).

### 5.2 `plugin/ava-review.lua` skips binding `<C-w>=` when an earlier `setup()` disables or remaps `reset_layout`

#### The Problem

In Neovim configurations that do not lazy-load `ava-review.nvim`, `init.lua` can execute `require("ava-review").setup({ keys = { reset_layout = false } })` (or remap `reset_layout = "g="`) before Neovim sources `plugin/ava-review.lua`. If `plugin/ava-review.lua` checked only `vim.fn.maparg("<C-w>=", "n") == ""`, it would see an empty `<C-w>=` slot and silently overwrite the user's opt-out after `setup()` ran.

#### The Solution

**File: `plugin/ava-review.lua`**

```lua {1-8}
local loaded_ava_review = package.loaded["ava-review"]
local should_bind_default_reset_layout = loaded_ava_review == nil
    or (
        type(loaded_ava_review.config) == "table"
        and type(loaded_ava_review.config.keys) == "table"
        and loaded_ava_review.config.keys.reset_layout == "<C-w>="
    )
if should_bind_default_reset_layout and vim.fn.maparg("<C-w>=", "n") == "" then
    ...
end
```

Inspecting `package.loaded["ava-review"]` without calling `require("ava-review")` avoids eagerly loading `lua/ava-review/init.lua` on every Neovim launch when `plugin/ava-review.lua` runs first (`loaded_ava_review == nil`), while honoring any earlier `setup()` override that disabled or remapped `reset_layout`.

### 5.3 `:AvaReview reset-layout` stays available in read-only sessions, `<C-w>=` appears in the cheatsheet, and shortcut tests allowlist `<C-w>=`

Alongside the `<C-w>=` mapping, this strand integrates layout reset into the command catalog, shortcuts cheatsheet<sup>G1</sup>, and shortcut validation suite:

- **Command dispatch keeps `:AvaReview reset-layout` enabled after an engine crash and the shortcuts cheatsheet<sup>G1</sup> renders the active reset shortcut:** `lua/ava-review/commands/schema/init.lua` registers the `"reset-layout"` subcommand (displayed in the Command Palette<sup>G3</sup> as `"Reset Layout"`, with `requires_session = true`, bringing the catalog to 20 subcommands) without gating it on `predicates.is_live_session`, so layout reset continues working when a review tab<sup>G9</sup> enters read-only mode<sup>G7</sup> (`[read-only]`) after the Rust engine crashes twice. `lua/ava-review/commands/dispatch.lua` routes both `:AvaReview reset-layout` (zero arguments) and `action("reset_layout")` to `session.reset_layout_current()`, and `lua/ava-review/views/cheatsheet.lua` renders `keys.reset_layout` under **Review Session & Agent**.
- **Shortcut tests allowlist `<C-w>=` explicitly without relaxing `g`-prefix rules:** `tests/lua/shortcut_conventions_spec.lua` enforces the Tier 1<sup>G6</sup> rule (requiring editable-buffer and session defaults in `ava-review.defaults.keys` to start with `g`, aside from `]x`/`[x` bracket jumps). Rather than relaxing Tier 1 for all `<C-w>*` bindings, this branch adds an explicit `APPROVED_WINDOW_OVERRIDES = { reset_layout = "<C-w>=" }` allowlist (documented in `AGENTS.md` and the "Four-tier Neovim shortcut convention" section of `docs/decisions.md`), keeping unapproved `<C-w>*` defaults rejected.

## 6. Interface changes

Terminal UI captures are blocked because this environment runs Neovim headlessly without a graphical terminal renderer. The wireframes below show how `<C-w>=` restores window layouts across vertical and horizontal topologies<sup>G12</sup>, alongside the updated Command Palette<sup>G3</sup> and cheatsheet<sup>G1</sup> modals.

```text
Case A: Sidebar + 2 Editor splits (or split diff) + Vertical Agent
        (180 cols, example config panel=40, agent=50)

Before <C-w>= (manually dragged):
+--------------------------+------+-----+--------------------------------+
| Diff Sidebar (70)        | Ed1  | Ed2 | Coding Agent (80)              |
|                          | (15) | (12)|                                |
+--------------------------+------+-----+--------------------------------+

After <C-w>= (or :AvaReview reset-layout):
+---------------+-----------------+-----------------+--------------------+
| Diff Sidebar  | Editor 1        | Editor 2        | Coding Agent       |
| (40, fixed)   | (44, equalized) | (43, equalized) | (50, fixed)        |
+---------------+-----------------+-----------------+--------------------+

Case B: Sidebar + Vertical Agent only (no Editor open)

Before <C-w>= (sidebar dragged wide):
+---------------------------------------+--------------------------------+
| Diff Sidebar (100)                    | Coding Agent (79)              |
+---------------------------------------+--------------------------------+

After <C-w>=:
+---------------+--------------------------------------------------------+
| Diff Sidebar  | Coding Agent                                           |
| (40, fixed)   | (139, unfixed: fills full editor slot)                 |
+---------------+--------------------------------------------------------+

Case C: Sidebar + 2 Editor splits + Horizontal Agent (50-line terminal)

After <C-w>=:
+---------------+---------------------------+----------------------------+
| Diff Sidebar  | Editor 1                  | Editor 2                   |
| (40, fixed)   | (69, equalized)           | (69, equalized)            |
+---------------+---------------------------+----------------------------+
| Horizontal Coding Agent (15 rows, winfixheight=true; clamped on short) |
+------------------------------------------------------------------------+

Key: fixed = local winfixwidth=true; unfixed = local winfixwidth=false.
```

```text
Command Palette (:AvaReview):
+------------------------------------------------------------------------+
| > reset                                                                |
+------------------------------------------------------------------------+
| ▸ Reset Layout  [reset-layout]                                         |
|     Reset sidebar and agent panel sizes for the visible layout and     |
|     equalize editor splits.                                            |
+------------------------------------------------------------------------+
```

```text
Cheatsheet (:AvaReview keys -> Review Session & Agent):
+------------------------------------------------------------------------+
| Review Session & Agent                                                 |
|   gP       Toggle or reopen diff sidebar panel                         |
|   <C-w>=   Reset review layout (sidebar, agent, and editor splits)     |
+------------------------------------------------------------------------+
```

## 7. Decisions

- **Bind `<C-w>=` globally in Normal mode so non-review tabs<sup>G9</sup> fall through to native window equalization instead of binding buffer-locally on Jpr buffers only.** A buffer-local mapping fails whenever focus moves to an unchanged worktree file, `:vnew`, `:help`, quickfix, or a floating window inside the review tab. Reverse this if users report third-party global `<C-w>=` wrappers that break despite `keys = { reset_layout = false }`.
- **Apply side-pane target sizes and `winfixwidth`/`winfixheight` locks first, then let Neovim's `:wincmd =` equalize middle editor splits<sup>G5</sup> (or expand an unpinned agent), instead of calculating split geometry in Lua.** Letting Neovim run `:wincmd =` handles arbitrary nested vertical splits, horizontal splits, and side-by-side split diffs<sup>G11</sup> natively. Reverse this if a user `eadirection` configuration prevents `:wincmd =` from equalizing middle editor widths.
- **Register `:AvaReview reset-layout` in the Command Palette<sup>G3</sup> and keep it enabled in a read-only session<sup>G7</sup> (`[read-only]`) after an engine crash, rather than exposing only `<C-w>=` and `<Plug>(ava-review-reset-layout)`.** Palette registration keeps parity with `:AvaReview panel` and `:AvaReview agent` and satisfies `AGENTS.md`'s schema-to-TUI invariant, while window resizing requires no Rust engine RPC. Reverse this if the Command Palette grows crowded with window-management commands.
- **Gate `<C-w>=` in `tests/lua/shortcut_conventions_spec.lua` behind a per-key allowlist (`APPROVED_WINDOW_OVERRIDES`) instead of allowing arbitrary `<C-w>*` defaults.** An explicit key-to-sequence map keeps accidental window-command overrides rejected on `just check`. Reverse this if several built-in window commands are overridden and warrant their own documented convention tier.

## 8. Deliberately not handled

- **Terminal mode (`"t"`) leaves `<C-w>=` unmapped:** `<C-w>` keeps its standard backward-kill-word behavior inside Claude Code and Codex terminals; reviewers exit Terminal mode (`<C-\><C-n>`) before pressing `<C-w>=`.
- **Window close and terminal resize autocmds leave horizontal coding-agent height untouched:** `layout.reconcile` still manages vertical widths only so manual horizontal height drags persist until the reviewer explicitly triggers `<C-w>=` or `:AvaReview reset-layout`.
- **Opening the diff sidebar<sup>G4</sup> when a horizontal coding-agent split<sup>G2</sup> is the sole window splits both panes 50/50:** Opening the sidebar with `gP` (`topleft vsplit`) places it left of the agent rather than above it; because `classify_tab_windows` sets `has_editor = false` and `compute_layout_widths` does not inspect horizontal splits, `compute_layout_widths` treats that state like a solo sidebar and leaves `panel_win` unpinned, letting `:wincmd =` split them 50/50.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. From the repository checkout, build the bundled `ava-review` binary (if not already built) and start Neovim with this checkout prepended to `runtimepath`, opening a local review session (no GitHub PR setup required):

   ```sh
   cargo build --release -p ava-review
   ```

   ```sh
   nvim -u NORC -i NONE --cmd "set rtp^=." -c "Jpr local"
   ```

2. Press `ga` to open the vertical coding-agent split<sup>G2</sup>, exit Terminal mode with `<C-\><C-n>` if focus stays in the agent, then focus the middle editor window<sup>G5</sup> and run `:vsplit` so four tiled windows are visible: diff sidebar<sup>G4</sup>, two editors, and vertical agent.
3. Focus the diff sidebar<sup>G4</sup> and widen it with `:vertical resize 70`, focus one editor split<sup>G5</sup> and shrink it with `:vertical resize 15`, and focus the coding agent<sup>G2</sup> and widen it with `:vertical resize 80`. Then press `<C-w>=` in Normal mode from any window in the tab.
   - **Before this change:** the sidebar<sup>G4</sup> stayed at `70` columns and the coding agent<sup>G2</sup> stayed at `80` columns because `winfixwidth` blocked Neovim's `:wincmd =` from restoring them.
   - **Now:** the sidebar<sup>G4</sup> returns to `panel_width` (`44` by default), the vertical agent returns to `agent_width` (when `nil`, ~40% of terminal columns with a 60-column target floor), and the two middle editor splits<sup>G5</sup> equalize across the remaining width.
4. Close both middle editor windows (`:q` in each) so only the diff sidebar<sup>G4</sup> and vertical agent remain, widen the sidebar with `:vertical resize 90`, and press `<C-w>=`.
   - **Before this change:** the sidebar<sup>G4</sup> remained stuck at `90` columns instead of restoring the editor slot to the coding agent<sup>G2</sup>.
   - **Now:** the sidebar<sup>G4</sup> returns to `panel_width` (`44` by default) and the vertical agent expands across the entire remaining editor width.
5. Open a new non-review tab<sup>G9</sup> with `:tabnew`, run `:vsplit`, shrink the left split with `:vertical resize 20`, and press `<C-w>=`. Confirm Neovim equalizes both splits normally without errors.
6. Switch back to the review tab<sup>G9</sup>, run `:AvaReview`, and type:

   > reset

   Confirm **Reset Layout** `[reset-layout]` appears and executes cleanly. Run `:AvaReview keys` and confirm `<C-w>=` appears under **Review Session & Agent**.
7. Run the automated Lua specs and full workspace check (covers all five topologies<sup>G12</sup>, split diff<sup>G11</sup>, float focus, horizontal agent height clamping, early `setup()` startup order, user mapping protection, and shortcut conventions):

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/layout_and_panel_toggle_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
   ```

   ```sh
   just check
   ```

   All Lua specs should print `: ok` and `just check` should exit `0`.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Cheatsheet | The centered floating modal showing active and disabled `ava-review.nvim` keyboard shortcuts, opened by `:AvaReview keys` or `?` in read-only review buffers. |
| **G2** Coding-agent split (coding agent) | The interactive Claude Code or Codex terminal opened inside a review tab<sup>G9</sup> via `ga` or `:AvaReview agent`. Tiled splits open vertically on the right (`ava_review_agent_vertical` in code) or horizontally at the bottom (`ava_review_agent_horizontal`); floating and breakout-tab modes are excluded from tiled layout reset. |
| **G3** Command Palette | The floating fuzzy-filterable command menu opened by running `:AvaReview` with no arguments or pressing `<leader>J`. |
| **G4** Diff sidebar (sidebar) | The collapsible pull-request file tree on the left edge of a review tab<sup>G9</sup>, toggled with `gP` or `:AvaReview panel` (`session.panel` in code). |
| **G5** Editor split (editor window) | Any tiled window in a review tab<sup>G9</sup> that is neither the diff sidebar<sup>G4</sup> nor a coding-agent split<sup>G2</sup>, such as changed files, unchanged worktree files, split diff<sup>G11</sup> base panes, the full branch diff stream, or `:help`. |
| **G6** Four-tier shortcut convention (Tier 1) | The repository's Neovim keybinding rule dividing shortcuts by surface: Tier 1 requires editable-buffer and session defaults to use a `g` prefix (aside from `]x`/`[x` jumps and explicitly allowlisted window commands), Tier 2 reserves `<leader>`, Tier 3 allows bare single keys in read-only panels, and Tier 4 uses `<C-*>` inside modals. |
| **G7** Read-only mode (read-only session) | A degraded review tab<sup>G9</sup> state entered when the Rust engine crashes twice mid-review (labeled `[read-only]` in the diff sidebar<sup>G4</sup> and statusline). Open diff buffers and comment drafts stay intact while GitHub and engine mutations are blocked. |
| **G8** Reconcile (reconciliation) | To automatically re-apply configured side-pane widths when review tab<sup>G9</sup> windows open, close, or the terminal resizes (`layout.reconcile` in code). Unlike a layout reset, reconciliation skips resizing when the open window combination and terminal width have not changed. |
| **G9** Review tab | A Neovim tab page hosting an active pull-request or local worktree review session (`session.by_tab` in code). All other Neovim tab pages are treated as non-review tabs. |
| **G10** Side pane | A fixed-role panel bordering the editor area in a review tab<sup>G9</sup>: the diff sidebar<sup>G4</sup>, a vertical coding-agent split<sup>G2</sup>, or a horizontal coding-agent split. Unlike split diff<sup>G11</sup> base panes, side panes resize to configured dimensions or expand on layout reset. |
| **G11** Split diff | Side-by-side diff mode (`:AvaReview toggle split`), which opens a read-only base pane (`base_win` or `left_win`, tagged `ava_review_side`) beside the file or stream pane so Neovim equalizes both halves as editor splits<sup>G5</sup>. |
| **G12** Topology (topologies) | The combination of tiled pane roles currently open in a review tab<sup>G9</sup> (which of the diff sidebar<sup>G4</sup>, editor windows, and vertical or horizontal coding-agent splits<sup>G2</sup> are visible), tracked as `topology_key` in code. |

</small>
