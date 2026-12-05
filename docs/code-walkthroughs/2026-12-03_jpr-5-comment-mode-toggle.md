# Show Active Comment Mode Indicators and Add Standalone Mode Toggle

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>38</td><td>Insertions (+)</td><td>1,082</td></tr>
> <tr><td>Added</td><td>3</td><td>Deletions (-)</td><td>300</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+782</td></tr>
> </table>

</small>

## 1. Purpose

When reviewing a pull request in `ava-review.nvim`, every new review comment targets either GitHub review drafts (`[github]`) or local-only agent threads<sup>G10</sup> (`[local]`). Before this change, the active comment destination<sup>G3</sup> stayed hidden until the reviewer opened a floating comment compose box<sup>G5</sup>, and could only be flipped with `<C-g>` from inside that box. A reviewer could not tell at a glance where their next comment would go or switch destinations before opening the comment compose box.

This change:

- Shows `[github]` or `[local]` in the statusline without loading review session<sup>G15</sup> code before a review starts (§4).
- Adds a clickable comment mode<sup>G3</sup> row above the file filter in the pull request sidebar<sup>G13</sup> header, color-coded for GitHub and local modes (§5).
- Adds the `gm` shortcut to toggle comment mode<sup>G3</sup> outside the compose box<sup>G5</sup>, blocks switches in read-only or unlinked local reviews, and updates the statusline, sidebar, and open compose windows together (§6).
- Adds `:AvaReview comment-mode [github | local]` and a `Switch Comment Mode` Command Palette<sup>G2</sup> entry that preselects the opposite mode (§7).

## 2. Background technical context

```text
plugin/
└── jpr.lua              (changed)
lua/ava-review/
├── init.lua             (changed)
├── keymaps.lua          (changed)
├── commands/
│   ├── dispatch.lua     (changed)
│   └── schema/          (changed)
├── comments/
│   ├── mode.lua         (new)
│   └── compose/         (changed)
├── render/
│   ├── statusline.lua   (changed)
│   └── panel/           (changed)
├── session/
│   ├── init.lua
│   └── comments.lua     (changed)
├── tui/
│   └── context.lua      (changed)
└── views/
    └── panel/           (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| `plugin/ava-review.lua` | Neovim startup script that registers `:AvaReview` and `<Plug>(ava-review-*)` mappings before `lua/ava-review/` loads. Invoking a command or mapping calls `init.lua` on first use. |
| `init.lua` | Main plugin module holding user settings, toast<sup>G18</sup> helpers, and `statusline()` (which skips loading `session/` until a review starts). Delegates key setup to `keymaps.lua`. |
| `keymaps.lua` | Binds global, review-session, diff-buffer, and tab-aware shortcuts from `ava-review.config.keys` to `<Plug>(ava-review-*)` mappings. Called by `init.lua`, `views/diff/`, and `views/panel/`. |
| `commands/dispatch.lua` | Parses `:AvaReview` commands, serves tab completion, and routes subcommands and `<Plug>(ava-review-*)` actions to `session/`. Validates arguments against `commands/schema/`. |
| `commands/schema/` | Catalog of all 21 `:AvaReview` subcommands, including `init.lua`, new `comment.lua`, and `predicates.lua`. Drives the Command Palette<sup>G2</sup> and `commands/dispatch.lua` completion. |
| `comments/mode.lua` | Pure helpers with no imports that compute a tab's comment mode<sup>G3</sup> and format `[github]`/`[local]` badges. Called by statusline, sidebar, compose, session, and palette. |
| `comments/compose/` | Floating Markdown editor (`init.lua`, `editor.lua`) for drafting comments. Updates `session.compose_destination` on `<C-g>` and lets `session/comments.lua` update the border title of an open unlocked compose window. |
| `render/statusline.lua` | Formats a review tab's statusline text from in-memory session fields without spawning processes or calling the engine. Called by `init.lua`'s `statusline()`. |
| `render/panel/` | Pure sidebar renderer (`init.lua`, `progress.lua`, and `header.lua` for `one_line` text sanitizing and sync status) that produces buffer lines, highlight spans, and clickable row numbers for `views/panel/`. |
| `session/init.lua` | Holds one active review session<sup>G15</sup> per Neovim tab, storing the latest engine snapshot<sup>G6</sup> (`view`), active comment destination<sup>G3</sup> (`compose_destination`), and crash read-only flag (`is_read_only`). Attaches submodules including `session/comments.lua` and `open_local.lua` (`:AvaReview local` and pull request upgrades). |
| `session/comments.lua` | Attaches comment and comment-mode actions onto `session/init.lua`. Guards mode changes and refreshes `views/panel/`, statuslines, and open `comments/compose/` boxes. |
| `tui/context.lua` | Reads the current tab's review session<sup>G15</sup>, cursor location, and comment mode<sup>G3</sup> into one table for `commands/schema/` visibility checks and Command Palette<sup>G2</sup> defaults. |
| `views/panel/` | Draws the pull request sidebar<sup>G13</sup> (`init.lua`) from `render/panel/` and handles its keys and clicks (`keymaps.lua`). Routes header pill clicks to `session/comments.lua`. |

</small>

## 3. Shape of the solution

A single field on the active tab's review session<sup>G15</sup>, `session.compose_destination`, remains the source of truth for where new comments go (`"github"` by default on linked pull request sessions<sup>G9</sup>, `"local"` when toggled or when the session is an unlinked local review<sup>G19</sup>). Four strands connect every reader and writer to that state without duplicating destination rules or adding Rust RPC traffic:

1. **Comment mode<sup>G3</sup> resolution and statusline display (§4):** `lua/ava-review/comments/mode.lua` holds mode validation, toggling, badge formatting, and session mode lookup with no module imports so `lua/ava-review/render/statusline.lua` can format `[github]` or `[local]` from in-memory session fields without loading `ava-review.session`.
2. **Sidebar header pill (§5):** `lua/ava-review/render/panel/progress.lua` and `lua/ava-review/render/panel/init.lua` render a dedicated clickable `comments: [github] (gm)` row right above the filter pill<sup>G7</sup>, and `lua/ava-review/views/panel/keymaps.lua` turns clicks on that row into a comment mode<sup>G3</sup> toggle.
3. **Standalone toggle and live UI sync (§6):** `lua/ava-review/session/comments.lua` validates target modes, blocks read-only sessions<sup>G14</sup> and unlinked local reviews, re-renders the pull request sidebar<sup>G13</sup>, runs Neovim's `:redrawstatus!` across all windows, and updates any open unlocked compose float<sup>G5</sup> (`compose.editor.sync_destination`). In the reverse direction, `<C-g>` inside a compose float calls `refresh_comment_mode_ui` so external triggers and in-window flips keep every indicator synchronized.
4. **Command Palette<sup>G2</sup> and command dispatch (§7):** `lua/ava-review/tui/context.lua`, `lua/ava-review/commands/schema/comment.lua`, and `lua/ava-review/commands/dispatch.lua` expose `:AvaReview comment-mode [github | local]` and a `Switch Comment Mode` Command Palette entry that preselects the opposite of the active mode.

```mermaid
flowchart LR
    subgraph Triggers["User triggers"]
        Key["gm shortcut in review buffers"]
        Click["Left click on sidebar pill line"]
        Cmd[":AvaReview comment-mode or Command Palette"]
        ComposeFlip["Ctrl-g inside open compose float"]
    end

    subgraph State["Session state and pure rules"]
        ModeHelper["lua/ava-review/comments/mode.lua (pure, no imports)"]
        SessionMut["session.set_comment_mode and toggle_comment_mode"]
        SessionField["session.compose_destination (github or local)"]
    end

    subgraph Surfaces["Live synchronized UI surfaces"]
        Statusline["Statusline badge via redrawstatus!"]
        Sidebar["PR sidebar header pill via panel.render"]
        ComposeFloat["Open compose float border via sync_destination"]
        PaletteCtx["Command Palette context and opposite-mode default"]
    end

    Key -->|"calls toggle_comment_mode_current"| SessionMut
    Click -->|"calls toggle_comment_mode"| SessionMut
    Cmd -->|"calls toggle or set_comment_mode_current"| SessionMut
    SessionMut -->|"validates and checks guards"| ModeHelper
    SessionMut -->|"writes destination"| SessionField
    SessionMut -->|"re-renders sidebar"| Sidebar
    SessionMut -->|"runs redrawstatus!"| Statusline
    SessionMut -->|"updates border title when unlocked"| ComposeFloat

    ComposeFlip -->|"writes destination"| SessionField
    ComposeFlip -->|"rewrites own border title"| ComposeFloat
    ComposeFlip -->|"calls refresh_comment_mode_ui"| Sidebar
    ComposeFlip -->|"calls refresh_comment_mode_ui"| Statusline

    SessionField -->|"read through get_active_mode_from_session"| ModeHelper
    ModeHelper -->|"formats badge from in-memory fields"| Statusline
    ModeHelper -->|"formats pill for panel render"| Sidebar
    ModeHelper -->|"supplies active mode"| PaletteCtx
```

> *All triggers outside the compose box<sup>G5</sup> route through `session.set_comment_mode` or `toggle_comment_mode`, updating `session.compose_destination` and refreshing the sidebar, statusline, and any open new-comment compose float whose destination is not locked; pressing `<C-g>` inside a compose float writes the same field, rewrites its own border title, and calls `refresh_comment_mode_ui` so indicators stay synchronized in both directions.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **`*_current`** | Wrappers on `ava-review.session` (`toggle_comment_mode_current`, `set_comment_mode_current`) that look up the active tab's review session<sup>G15</sup> before mutating it. |
> | **`redrawstatus!`** | Neovim command forcing statuslines in all windows to redraw immediately. |
> | **`panel.render`** | Sidebar redraw helper in `lua/ava-review/views/panel/init.lua`. |
> | **`sync_destination`** | Live border-title updater in `lua/ava-review/comments/compose/editor.lua` for open compose floats<sup>G5</sup> with `allow_destination_toggle = true`. |
> | **`refresh_comment_mode_ui`** | Helper in `lua/ava-review/session/comments.lua` that re-renders the open sidebar and runs `:redrawstatus!`. |
> | **`get_active_mode_from_session`** | Pure lookup in `lua/ava-review/comments/mode.lua` that resolves `"github"` or `"local"` from in-memory session fields. |

## 4. Computing active comment mode without loading session code keeps statusline redraws cheap

This section covers the first strand of the change: computing the active comment mode<sup>G3</sup> for any review session<sup>G15</sup> and showing it in the statusline without breaking lazy startup.

### 4.1 `lua/ava-review/comments/mode.lua` centralizes comment mode checks and badge formatting with no imports

Neovim evaluates `require("ava-review").statusline()` on every statusline redraw even when the user never opens a review. In `lua/ava-review/init.lua`, `M.statusline()` avoids startup work by checking `package.loaded["ava-review.session"]` and returning `""` without loading `ava-review.session`. Keeping `lua/ava-review/render/statusline.lua` free of `ava-review.session` and `ava-review.comments.compose` imports preserves the `render/` layer's pure-module boundary so direct callers (such as unit tests or custom user statuslines requiring `ava-review.render.statusline`) never pull session, panel, or RPC modules into memory.

`lua/ava-review/comments/mode.lua` breaks that coupling by holding five pure functions with no `require` calls:

- `is_valid_mode(mode)`: accepts only `"github"` or `"local"`.
- `build_badge_from_mode(mode)`: formats `"local"` as `"[local]"` and everything else as `"[github]"`.
- `toggle_mode_value(mode)`: flips `"local"` to `"github"` and any other value to `"local"`.
- `is_unlinked_local_session(session)`: detects an unlinked local session<sup>G19</sup> that has not been linked to a GitHub pull request.
- `get_active_mode_from_session(session)`: resolves the effective active comment mode<sup>G3</sup> for any review session<sup>G15</sup> table.

`lua/ava-review/render/statusline.lua`, `lua/ava-review/render/panel/progress.lua`, `lua/ava-review/views/panel/init.lua`, `lua/ava-review/comments/compose/editor.lua`, `lua/ava-review/comments/compose/init.lua`, `lua/ava-review/session/comments.lua`, and `lua/ava-review/tui/context.lua` all call this module, eliminating duplicate inline checks for unlinked local reviews and badge strings.

### 4.2 Detecting unlinked local reviews checks for a linked pull request before leftover local fields

An unlinked local review<sup>G19</sup> started with `:AvaReview local` can be upgraded in place to a linked pull request session<sup>G9</sup> once `:AvaReview sync` discovers a matching pull request on GitHub. A review session<sup>G15</sup> table records how it started in `session.mode` (`"pr"` or `"local"`), its GitHub pull request number in `session.number` (absent until linked), and the latest engine snapshot<sup>G6</sup> in `session.view` (`view.pr` for linked pull requests and `view.localContext` for local worktree reviews). During an upgrade, `session.view.pr` becomes a table even if `view.localContext` is still populated, so `is_unlinked_local_session` resolves in strict priority order:

**File: `lua/ava-review/comments/mode.lua`**

```lua {4-15,18-25}
function M.is_unlinked_local_session(session)
    if type(session) ~= "table" then
        return false
    end
    local view = type(session.view) == "table" and session.view or nil
    if view ~= nil and type(view.pr) == "table" then
        return false
    end
    if session.mode == "local" then
        return true
    end
    return type(session.number) ~= "number" and view ~= nil and type(view.localContext) == "table"
end

function M.get_active_mode_from_session(session)
    if M.is_unlinked_local_session(session) then
        return "local"
    end
    if type(session) == "table" and session.compose_destination == "local" then
        return "local"
    end
    return "github"
end
```

Worked examples showing how boundary inputs resolve:

1. **Fresh linked PR session<sup>G9</sup>** (`{ number = 42, mode = "pr", compose_destination = nil, view = { pr = { number = 42 } } }`): `view.pr` is a table so `is_unlinked_local_session` returns `false`; `compose_destination` is not `"local"`, so `get_active_mode_from_session` returns `"github"`.
2. **Linked PR session<sup>G9</sup> toggled to local** (`{ number = 42, compose_destination = "local", view = { pr = { number = 42 } } }`): `is_unlinked_local_session` returns `false`; `compose_destination == "local"` matches, returning `"local"`.
3. **Unlinked local session<sup>G19</sup> before first engine snapshot<sup>G6</sup>** (`{ mode = "local", compose_destination = "github", view = {} }`): `view.pr` is nil and `session.mode == "local"` returns `true`, so `get_active_mode_from_session` returns `"local"` regardless of `compose_destination`.
4. **Upgraded local session** (`{ mode = "pr", number = 99, compose_destination = nil, view = { pr = { number = 99 }, localContext = { branch = "feat" } } }`): `view.pr` short-circuits `is_unlinked_local_session` to `false` before `localContext` is checked, so active comment mode<sup>G3</sup> resolves cleanly to `"github"`.
5. **Partial local session without `session.mode` set** (`{ view = { localContext = { branch = "feat/x" } } }`): `view.pr` is nil and `session.mode` is nil, so the final fallback check sees no numeric `session.number` and a `view.localContext` table, returning `true` and resolving active mode to `"local"`.

### 4.3 The statusline shows `[github]` or `[local]` after the pull request or branch label once session data loads

Using the pure helper from §4.1, `build_statusline_from_session` in `lua/ava-review/render/statusline.lua` inserts the `[github]` or `[local]` badge right after the `PR #<n>` or `LOCAL <branch>` label (and any `[read-only]` marker), before git worktree status and review counts:

**File: `lua/ava-review/render/statusline.lua`**

```lua {9-10}
function M.build_statusline_from_session(session)
    ...
    local local_ctx = type(view.localContext) == "table" and view.localContext or nil
    ...
    if type(view.pr) ~= "table" and local_ctx == nil then
        segments[#segments + 1] = "Loading…"
        return table.concat(segments, " · ")
    end
    local active_mode = comment_mode.get_active_mode_from_session(session)
    segments[#segments + 1] = comment_mode.build_badge_from_mode(active_mode)
    ...
end
```

Placing the badge after the `Loading…` early return keeps loading statuslines (`PR #42 · Loading…` and `PR #42 · [read-only] · Loading…`) uncluttered until the engine supplies either `view.pr` or `view.localContext`. Placing it ahead of git worktree status (`dirty`, ahead/behind commits) and the `viewed`, `drafts`, and `local` counts keeps it visible even when Neovim truncates narrow statuslines from the right.

## 5. The pull request sidebar header adds a clickable comment mode row

This section covers the second strand of the change: displaying the active comment mode<sup>G3</sup> as a clickable row in the pull request sidebar<sup>G13</sup> header so reviewers see and toggle it even without integrating `ava-review.statusline()`.

### 5.1 The comment mode row sits above the file-filter row with mode-specific colors and single-line key hints

Default pull request sidebars are 44 columns wide, where pull request titles wrap across lines and the sync line<sup>G17</sup> (`synced 12s ago` or an error message) varies in width. Placing comment mode<sup>G3</sup> on its own row (`comments: [github] (gm)`) directly above the clickable filter pill<sup>G7</sup> (`filter: [u] all files`) avoids crowding and gives the row its own mouse hit target.

In `lua/ava-review/render/panel/progress.lua`, `add_comment_mode_pill_line` appends the comment mode pill<sup>G4</sup> to the panel's `content` builder (using `COMMENT_MODE_PREFIX = "comments: "` and `header.one_line` from `render/panel/header.lua`), records three 0-based byte-offset highlight spans, and returns the row's 1-based line number for click matching:

**File: `lua/ava-review/render/panel/progress.lua`**

```lua {2-12,17-34}
function M.add_comment_mode_pill_line(content, active_mode, toggle_key, is_unlinked_local)
    local effective_mode = is_unlinked_local and "local" or (active_mode == "local" and "local" or "github")
    local badge = comment_mode.build_badge_from_mode(effective_mode)
    local key_hint = ""
    if not is_unlinked_local and type(toggle_key) == "string" and toggle_key ~= "" then
        local clean_key = header.one_line(toggle_key)
        if clean_key ~= "" then
            key_hint = (" (%s)"):format(clean_key)
        end
    end
    local text = COMMENT_MODE_PREFIX .. badge .. key_hint
    content.add_line(text)
    local line_index = #content.lines - 1
    local badge_start = #COMMENT_MODE_PREFIX
    local badge_end = badge_start + #badge
    content.highlights[#content.highlights + 1] = {
        line = line_index,
        col_start = 0,
        col_end = badge_start,
        group = "AvaReviewMuted",
    }
    content.highlights[#content.highlights + 1] = {
        line = line_index,
        col_start = badge_start,
        col_end = badge_end,
        group = effective_mode == "local" and "AvaReviewThreadLocal" or "AvaReviewThreadPublished",
    }
    if key_hint ~= "" then
        content.highlights[#content.highlights + 1] = {
            line = line_index,
            col_start = badge_end,
            col_end = #text,
            group = "AvaReviewMuted",
        }
    end
    return #content.lines
end
```

Three constraints shape this helper:

- **Reused thread colors:** `[github]` uses `AvaReviewThreadPublished` (linked to `DiagnosticInfo`) and `[local]` uses `AvaReviewThreadLocal` (linked to `DiagnosticHint`), while `"comments: "` and `" (gm)"` use `AvaReviewMuted` (linked to `Comment`) so the active mode stands out without inventing new highlight groups.
- **Honest key hints:** The ` (<key>)` suffix is omitted when `is_unlinked_local` is true (because toggling is locked to `[local]`) and when the user disables the binding (`setup({ keys = { comment_mode = false } })`).
- **Single-line buffer safety:** User-configured custom key strings pass through `header.one_line(toggle_key)` so embedded newlines cannot cause `nvim_buf_set_lines` to reject the line or shift row numbers.

### 5.2 The sidebar renderer records the comment mode row number so clicking it toggles comment mode

`render_panel_header` in `lua/ava-review/render/panel/init.lua` calls `progress.add_comment_mode_pill_line` immediately after the sync line<sup>G17</sup> and before `progress.add_filter_pill_line`, returning `comment_mode_line` in the `M.build` result table alongside `filter_line`, `summary_line`, and `conversation_line`. Because this adds one header row above the filter pill<sup>G7</sup>, every line from `filter_line` downward shifts by `+1` in panel renders and tests.

`lua/ava-review/views/panel/init.lua` reads `require("ava-review").config.keys.comment_mode` (coercing `nil` or `false` to `false` so `render.build` omits the key hint instead of falling back to its `"gm"` default) and `comment_mode.get_active_mode_from_session(session)`, passes both into `render.build`, and stores `panel.comment_mode_line = built.comment_mode_line`. In `lua/ava-review/views/panel/keymaps.lua`, `handle_left_click` checks `click.line == panel.comment_mode_line` right ahead of `panel.filter_line` and calls `require("ava-review.session").toggle_comment_mode(session)`, so clicking the sidebar pill<sup>G4</sup> runs the same read-only and unlinked-local checks and UI refreshes as keyboard toggles (§6.1).

## 6. Toggling comment mode outside the compose box checks session state and updates every review surface

This section covers the third strand of the change: mutating comment mode<sup>G3</sup> outside the compose box<sup>G5</sup> while enforcing session guards, keeping open compose floats synchronized, and binding `gm` across review buffers.

### 6.1 Session comment-mode updates validate the target mode, reject locked sessions, and redraw indicators

Every trigger outside the compose box<sup>G5</sup> (`gm`, sidebar pill<sup>G4</sup> clicks, `:AvaReview comment-mode [github | local]`, and the Command Palette<sup>G2</sup>) routes through two private helpers in `lua/ava-review/session/comments.lua`, `set_session_comment_mode` and `toggle_session_comment_mode`. The module attaches them onto `ava-review.session` as `set_comment_mode` and `toggle_comment_mode` (for an explicit review session<sup>G15</sup>) and as `set_comment_mode_current` and `toggle_comment_mode_current` (looking up the active tab's session automatically).

```mermaid
stateDiagram-v2
    state "Linked PR ([github])" as LinkedGithub
    state "Linked PR ([local])" as LinkedLocal
    state "Unlinked local review ([local])" as UnlinkedLocal
    state "Read-only after engine crash" as ReadOnlyLocked

    [*] --> LinkedGithub: Open linked pull request session
    [*] --> UnlinkedLocal: Open unlinked local review (:AvaReview local)

    LinkedGithub --> LinkedLocal: gm, pill click, :AvaReview comment-mode local, or compose Ctrl-g
    LinkedLocal --> LinkedGithub: gm, pill click, :AvaReview comment-mode github, or compose Ctrl-g

    UnlinkedLocal --> UnlinkedLocal: Toggle or set github (blocked with info toast, stays local)
    UnlinkedLocal --> LinkedGithub: :AvaReview sync links a pull request (upgrade_local_session_to_pr)

    LinkedGithub --> ReadOnlyLocked: Repeated engine crash (is_read_only = true)
    LinkedLocal --> ReadOnlyLocked: Repeated engine crash (is_read_only = true)
    UnlinkedLocal --> ReadOnlyLocked: Repeated engine crash (is_read_only = true)
    ReadOnlyLocked --> ReadOnlyLocked: Any toggle or set (rejected via report_read_only)
```

> *Comment mode<sup>G3</sup> toggles freely only in writable linked pull request sessions<sup>G9</sup>; unlinked local reviews stay locked to `[local]` until `:AvaReview sync` upgrades the session to a pull request, and read-only sessions<sup>G14</sup> reject all mutations.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **`is_read_only`** | Flag set on the review session<sup>G15</sup> after a second unexpected Rust engine crash. |
> | **`report_read_only`** | Helper on `ava-review.session` that displays an error toast<sup>G18</sup> instructing the reviewer to run `:AvaReview close` and reopen. |
> | **`upgrade_local_session_to_pr`** | Function in `lua/ava-review/session/open_local.lua` that transitions an unlinked local session<sup>G19</sup> to a linked pull request session<sup>G9</sup> in place. |

Guard order in `set_session_comment_mode` is deliberate:

1. **Validate `target_mode` first** (`comment_mode.is_valid_mode`): invalid input such as `:AvaReview comment-mode bogus` reports an argument error even in a read-only session<sup>G14</sup> or unlinked local review<sup>G19</sup>, rather than a misleading state error.
2. **Reject read-only sessions<sup>G14</sup>** (`session.is_read_only`, set after a second unexpected engine crash): calls `ava-review.session.report_read_only(session)` to show an error toast<sup>G18</sup> telling the reviewer to run `:AvaReview close` and reopen, without changing `session.compose_destination`.
3. **Guard unlinked local sessions<sup>G19</sup>** (`comment_mode.is_unlinked_local_session`): attempting `"github"` (or toggling via `toggle_session_comment_mode`) emits an info toast<sup>G18</sup> explaining that mode is locked to `[local]` until `:AvaReview sync` links a pull request. Explicitly setting `"local"` returns `true` without writing `session.compose_destination` (leaving it `nil` so a future pull request upgrade defaults cleanly to `[github]`), refreshes the UI, and confirms `"comment mode: [local]"`.
4. **Mutate and synchronize:** assigns `session.compose_destination = target_mode`, calls `compose.editor.sync_destination(session, target_mode)` when a compose float<sup>G5</sup> is open (`session.compose ~= nil`), calls `refresh_comment_mode_ui(session)`, and displays a success toast<sup>G18</sup> (`"comment mode: [github]"` or `"comment mode: [local]"`).

`refresh_comment_mode_ui` re-renders the pull request sidebar<sup>G13</sup> (`require("ava-review.views.panel").render(session, session.view or {})`) when open and runs `pcall(vim.cmd, "redrawstatus!")`. Explicit `:redrawstatus!` is required because Neovim does not automatically redraw statuslines of background windows when a toggle fires from a floating compose window or mouse click. `lua/ava-review/session/open_local.lua` calls `pcall(vim.cmd, "redrawstatus!")` inside `upgrade_local_session_to_pr` for the same reason: because unlinked local reviews leave `session.compose_destination` unset (`nil`), upgrading immediately flips the statusline from `[local]` to `[github]`.

### 6.2 Open comment compose windows stay in sync with external mode toggles unless their destination is locked

When `lua/ava-review/comments/compose/editor.lua` opens a compose float<sup>G5</sup>, `M.open` now persists `allow_destination_toggle = opts.allow_destination_toggle == true` on `session.compose`. That flag separates new-comment compose floats whose destination can change from locked floats: replies to existing threads, comment edits, promotions of a local agent thread<sup>G10</sup> to GitHub, and comments on unpushed local-only worktree files<sup>G20</sup> (files absent from GitHub's pull request diff).

- **External toggle to open compose float<sup>G5</sup>:** `M.sync_destination(session, origin)` checks `compose.allow_destination_toggle` and `nvim_win_is_valid(compose.win)`. If both hold, it updates the compose float's destination field (`compose.origin = origin`) and rewrites the rounded border title via `update_compose_window_title(compose)`. If the open float is locked (for example, replying to a GitHub thread or commenting on an unpushed file<sup>G20</sup>), `sync_destination` returns without altering the float while `session.compose_destination`, the statusline, and the sidebar pill<sup>G4</sup> still update for future new comments.
- **Compose `<C-g>` to indicators:** `flip_destination` flips `compose.origin`, persists `session.compose_destination = compose.origin`, updates the float border title, and calls `require("ava-review.session").refresh_comment_mode_ui(session)` so the statusline and sidebar pill<sup>G4</sup> match the float live before the user submits or closes it.

`lua/ava-review/comments/compose/init.lua` removes its private `is_unlinked_local_session` helper and delegates both unlinked detection and initial default mode resolution to `lua/ava-review/comments/mode.lua`.

### 6.3 The `gm` shortcut uses a `g`-prefixed review binding and preserves native Vim `gm` outside review tabs

`keys.comment_mode = "gm"` is added to `M.defaults.keys` in `lua/ava-review/init.lua` and wired through `<Plug>(ava-review-comment-mode)` in `plugin/ava-review.lua` so users can remap or disable it (`keys = { comment_mode = false }`).

Binding happens in two places inside `lua/ava-review/keymaps.lua`:

- **Review buffers (`bind_session_keys`):** binds `gm` buffer-locally on changed diff files, base splits<sup>G1</sup> (the read-only left-hand base revision in split diff view), the PR sidebar<sup>G13</sup>, the full diff stream<sup>G8</sup>, and the PR conversation view<sup>G12</sup>.
- **Non-changed worktree buffers (`bind_tab_aware_comment_mode_key`):** called from `lua/ava-review/views/diff/init.lua` whenever `M.reconcile` scans the review tab's windows to apply diffs and shortcuts, alongside the sibling tab-aware shortcuts (`full_diff`, `pr_comment`, and `toggle_panel`). It registers a buffer-local `expr` mapping that returns `<Plug>(ava-review-comment-mode)` only when `package.loaded["ava-review.session"]` is loaded and reports an active review session<sup>G15</sup> in the current tab, and otherwise returns literal `"gm"` so native Vim `gm` (move to middle of screen line) still works if the user views the same file in a non-review tab.

`lua/ava-review/views/cheatsheet.lua` adds the configured `keys.comment_mode` binding (or `(disabled)` when set to `false`) under the `Review Session & Agent` section so `?` and `:AvaReview keys` advertise both `gm` and clicking the sidebar pill<sup>G4</sup>.

## 7. `:AvaReview comment-mode` and the Command Palette expose mode switching from a split comment command schema

This section covers the fourth strand of the change: exposing comment-mode switching through `:AvaReview comment-mode` and the interactive Command Palette<sup>G2</sup>.

### 7.1 Extracting comment commands into `schema/comment.lua` adds `Switch Comment Mode` with the opposite mode preselected

Adding the 21st `:AvaReview` subcommand pushed `lua/ava-review/commands/schema/init.lua` past the repository's 400-line module threshold. Mirroring the existing `lua/ava-review/commands/schema/open.lua` split, both `:AvaReview comment` (`create_comment_command_spec`) and the new `:AvaReview comment-mode` (`create_comment_mode_command_spec`) now live in `lua/ava-review/commands/schema/comment.lua`, wired into `create_command_specs()` in `lua/ava-review/commands/schema/init.lua`.

`lua/ava-review/tui/context.lua` populates `comment_mode = current_session ~= nil and comment_mode.get_active_mode_from_session(current_session) or nil` in `create_context_from_session`. The new command definition uses that context in two ways:

- **Palette visibility:** `when = predicates.is_live_linked_pr_session` hides `Switch Comment Mode [comment-mode]` in the Command Palette<sup>G2</sup> whenever there is no active session, the session is a read-only session<sup>G14</sup>, or the session is an unlinked local review<sup>G19</sup>.
- **Opposite-mode default in the stepper<sup>G16</sup>:** selecting `Switch Comment Mode` opens a one-step select step (`id = "mode"`) offering `GitHub Comments [github]` and `Local Agent Comments [local]`. Its default function preselects `"github"` when `context.comment_mode == "local"` and `"local"` otherwise, so pressing `<CR>` twice in the Command Palette<sup>G2</sup> toggles the mode without extra navigation.

### 7.2 Running `:AvaReview comment-mode` directly toggles without arguments or sets `github` or `local` explicitly

In `lua/ava-review/commands/dispatch.lua`, `comment-mode` joins `OPTIONAL_ARG_SUBCOMMANDS` (the table of `:AvaReview` subcommands that accept zero or one argument), and `M.action` maps `"comment_mode"` to `session.toggle_comment_mode_current` so `<Plug>(ava-review-comment-mode)` (used by `gm`) toggles the active tab's mode:

- `:AvaReview comment-mode` (no argument) calls `session.toggle_comment_mode_current()`.
- `:AvaReview comment-mode github` and `:AvaReview comment-mode local` validate the argument against `schema.subcommand_arg_completions("comment-mode")` (the same schema lookup `M.complete` reads for Neovim command-line tab completion) and call `session.set_comment_mode_current(arg)`.
- An unknown single argument emits an error listing the valid modes (`github, local`); passing more than one argument emits `"too many arguments for :AvaReview comment-mode"`.

## 8. Interface changes

Live terminal screenshots are blocked because no GUI terminal capture host is available in this headless environment (and `ava-review.nvim` has no web server or browser), so the wireframe below shows the changed Neovim surfaces.

```text
1. Statusline (jpr.statusline())
   Linked PR (default):    PR #42 · [github] · 2/5 viewed · 1 drafts
   Linked PR (toggled):    PR #42 · [local] · 2/5 viewed · 1 local
   Read-only PR:           PR #42 · [read-only] · [github] · 2/5 viewed
   Unlinked local review:  LOCAL feat/auth · [local] · dirty · 0/3 viewed
   Loading PR (unchanged): PR #42 · Loading…

2. PR sidebar header (44-col default width)
   Linked PR (github mode)                     Unlinked local review
   ┌──────────────────────────────────────────┐ ┌──────────────────────────────────────────┐
   │ #42 Fix session retry backoff            │ │ LOCAL feat/auth vs main                  │
   │ feat/retry -> main                       │ │ ░░░░░░░░░░░░░░░░  0/3 (0%)               │
   │ ██████░░░░░░░░░░  2/5 (40%)              │ │ viewed 0/3 · threads 0                   │
   │ viewed 2/5 · threads 0 · drafts 1        │ │ local only · :AvaReview sync to link PR        │
   │ synced 12s ago                           │ │ comments: [local]                        │
   │ comments: [github] (gm)                  │ │ filter: [u] all files                    │
   │ filter: [u] all files                    │ │                                          │
   │                                          │ │   📄 Diff summary                        │
   │   📄 Diff summary                        │ │   💬 Local Notes                         │
   │   💬 Conversation [2]                    │ └──────────────────────────────────────────┘
   └──────────────────────────────────────────┘
   Clicking `comments: [github] (gm)` flips to `comments: [local] (gm)` (or notifies in local mode).

3. Command Palette (:AvaReview / <leader>a) and follow-up stepper (writable linked PR only)
   ┌─────────────────── Ava Review Commands ───────────────────┐
   │ > comment-mode                                     │
   │   Switch Comment Mode               [comment-mode] │
   │     Choose whether new comments default to GitHub  │
   │     review drafts or local agent threads.          │
   └────────────────────────────────────────────────────┘
                          │ <CR>
                          ▼
   ┌────────────── Default Comment Mode ────────────────┐
   │   GitHub Comments                         [github] │
   │ > Local Agent Comments                     [local] │  <- opposite mode preselected
   │     Open new comment boxes targeting local-only    │
   │     threads for the coding agent.                  │
   └────────────────────────────────────────────────────┘

4. Live compose float sync (when gm / :AvaReview comment-mode or <C-g> fires)
   ╭──────────────────────────── [github] README.md:2 ─────────────────────────────╮
   │  <C-g> flips float border AND immediately updates statusline + sidebar pill   │
   │  :AvaReview comment-mode local flips statusline + sidebar pill AND this float title │
   ╰─ <C-s> save · <C-g> flip dest · <M-s> other dest · <C-g>s suggest · q cancel ─╯

5. Help cheatsheet (? / :AvaReview keys) and top-right floating toast stack (jpr.notify)
   Review Session & Agent                      ╭────────── jpr ──────────╮
     gp  New standalone PR comment             │ comment mode: [local]   │  (green success toast)
     gm  Toggle default comment mode           ╰─────────────────────────╯
         ([github] / [local], or click         ╭────────── jpr ──────────╮
         sidebar pill)                         │ comment mode is locked  │  (blue info toast in
                                               │ to [local] for an ...   │   unlinked local review)
                                               ╰─────────────────────────╯
```

## 9. Decisions

- **Extract `lua/ava-review/comments/mode.lua` as a dependency-free module instead of adding mode helpers to `ava-review.session` or `ava-review.comments.compose`.** Folding the helpers into `ava-review.session` or `compose` was rejected because `ava-review.statusline()` guarantees zero-cost lazy startup and must never load session or RPC code before a review starts. This decision would only be reversed if `ava-review.statusline()` dropped its lazy-startup requirement.
- **Render the sidebar comment mode<sup>G3</sup> indicator on its own header row (`comments: [github] (gm)`) directly above the `filter:` row instead of appending it to the pull request title or sync line<sup>G17</sup>.** Appending to existing header lines was rejected because default 44-column sidebars wrap long titles and a shared row loses clean full-row mouse hit-testing. This choice would be reversed if the sidebar header moved to a wider multi-widget toolbar layout.
- **Bind the standalone comment mode<sup>G3</sup> toggle to `gm` (a `g`-prefixed review shortcut) with fallback to native Vim `gm` outside review tabs on unmodified worktree files, instead of a `<leader>` key or bare `m`.** A `<leader>` default was rejected because the plugin's shortcut convention reserves `<leader>` strictly for top-level panel openers (Command Palette<sup>G2</sup> `<leader>a` and Agent Panel `<leader>A`), and bare `m` collides with Vim marks in editable diff buffers. This choice would be reversed only if the user explicitly requests another default shortcut.
- **Keep `session.compose_destination` as the sole Lua-side source of truth and redraw all window statuslines via `:redrawstatus!` instead of adding a second state field or storing mode in the Rust engine protocol.** A second field risks drift between `<C-g>` and `gm`, and Rust-side storage would bump the protocol unnecessarily for pure Neovim UI state. This decision would be reversed if active comment mode<sup>G3</sup> needs to persist across Neovim restarts or be shared with the standalone CLI.
- **Hide `Switch Comment Mode` in the Command Palette<sup>G2</sup> for unlinked local reviews and read-only sessions<sup>G14</sup> while giving explicit feedback toasts<sup>G18</sup> on `gm`, sidebar pill<sup>G4</sup> clicks, and direct `:AvaReview comment-mode`.** Showing a disabled palette entry was rejected because existing PR-only commands (`:AvaReview submit`, `:AvaReview suggest`) already hide via `is_live_linked_pr_session`, whereas ignoring a direct keypress silently leaves users guessing why nothing changed. This would be reversed if the Command Palette adds explicit disabled-row explanations.
- **Split the `:AvaReview comment` and `:AvaReview comment-mode` command definitions into `lua/ava-review/commands/schema/comment.lua` instead of keeping all 21 definitions in `lua/ava-review/commands/schema/init.lua`.** Keeping everything in `init.lua` was rejected because adding `comment-mode` pushed that file past 400 lines; extracting `comment.lua` matches the existing `schema/open.lua` pattern. This choice would be reversed only if command definitions move to a generated table.

## 10. Deliberately not handled

- **Rust engine and protocol (`crates/`):** No engine state, CLI flags, or JSON-RPC messages changed; `PROTOCOL_VERSION` remains `13`.
- **Cross-restart persistence:** Active comment mode<sup>G3</sup> lives in memory on the active Neovim tab's review session<sup>G15</sup> and resets to `[github]` when a new pull request session opens.
- **Overriding locked compose floats<sup>G11</sup>:** Compose floats<sup>G5</sup> opened for thread replies, comment edits, local-to-GitHub thread promotions, and unpushed local-only worktree files<sup>G20</sup> remain locked (`allow_destination_toggle = false`) even if `:AvaReview comment-mode` runs while they are open.
- **New `<leader>` keybindings:** No `<leader>` shortcut was added; `gm` follows the plugin's `g`-prefixed editor-buffer shortcut convention and remains remappable or disableable through `setup({ keys = { comment_mode = ... } })`.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Build the release engine binary before starting a review session<sup>G15</sup>:

   ```sh
   cargo build --release -p ava-review
   ```

2. Launch Neovim in a checkout of this branch with the plugin on `runtimepath` and the `ava-review` statusline active:

   ```sh
   nvim --clean --cmd "set rtp+=." --cmd "set statusline=%!v:lua.require('ava-review').statusline()"
   ```

3. Start an unlinked local review<sup>G19</sup> to verify locked `[local]` mode without GitHub credentials:

   > :AvaReview local

   - Confirm the statusline shows `LOCAL <branch> · [local] · ...`.
   - Confirm the PR sidebar<sup>G13</sup> header shows `comments: [local]` with no `(gm)` suffix, directly above `filter: [u] all files`.
   - Press `gm` (or click `comments: [local]`): confirm Neovim shows a blue info toast<sup>G18</sup> stating that comment mode<sup>G3</sup> is locked to `[local]` until linked with `:AvaReview sync`.
   - Open `:AvaReview` (or `<leader>a`): confirm `Switch Comment Mode` is hidden.

4. Open a real GitHub pull request review session<sup>G15</sup>:

   > :AvaReview open

   - Confirm the statusline shows `PR #<n> · [github] · ...` and the PR sidebar<sup>G13</sup> header shows `comments: [github] (gm)`.

5. Exercise every toggle path and verify live synchronization across surfaces:
   - Press `gm` in a diff buffer, the PR sidebar<sup>G13</sup>, or the full diff stream<sup>G8</sup>: confirm the statusline, sidebar pill<sup>G4</sup> (`comments: [local] (gm)`), and green toast<sup>G18</sup> notification all switch immediately.
   - Click `comments: [local] (gm)` in the PR sidebar<sup>G13</sup> with the mouse: confirm it switches back to `[github]`.
   - Run `:AvaReview comment-mode local` and `:AvaReview comment-mode github`, then open `<leader>a` (`:AvaReview`) and select `Switch Comment Mode [comment-mode]`: confirm the follow-up stepper<sup>G16</sup> preselects the opposite mode and confirming updates both indicators.
   - Open a new comment compose float<sup>G5</sup> (`gc`), press `<C-g>` to flip destination inside the float, and confirm the statusline and sidebar pill<sup>G4</sup> update immediately while the float stays open.
   - Press `?` (or run `:AvaReview keys`) and confirm `gm` appears under `Review Session & Agent`.
   - Open a non-changed file in a separate non-review tab (`:tabnew README.md`) and press `gm`: confirm native Vim middle-of-line cursor motion still works.

6. Run the dedicated comment mode<sup>G3</sup> Lua spec and the full workspace verification suite:

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/comment_mode_spec.lua
   ```

   ```sh
   just check
   ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Base split (split-diff base buffer) | The read-only left-hand buffer opened beside a changed file in side-by-side split diff view, showing the file's base revision text (`ava-review://base/...`). |
| **G2** Command Palette | The floating fuzzy-filterable menu opened with bare `:AvaReview` or `<leader>a` that lists every currently executable review command with labels, `[id]` badges, and hover help text. |
| **G3** Comment mode (comment destination) | The active default target for new review comments in a review tab: GitHub review drafts (`[github]`) or local-only agent threads<sup>G10</sup> (`[local]`). Stored on the session as `compose_destination` and inside an open compose window as `compose.origin`. |
| **G4** Comment mode pill (sidebar pill) | The dedicated clickable row (`comments: [github] (gm)` or `comments: [local] (gm)`) in the pull request sidebar<sup>G13</sup> header above the file filter. Clicking it toggles the active comment mode<sup>G3</sup>. |
| **G5** Compose float (compose box) | The centered floating Markdown editor window in Neovim where a reviewer drafts, edits, replies to, or promotes a review comment. Pressing `<C-g>` inside an unlocked new-comment window flips its destination between `[github]` and `[local]`. |
| **G6** Engine snapshot | The latest JSON view of a pull request or local worktree (`SessionView`, stored on `session.view`) sent by the background `ava-review` Rust process to Neovim. It holds file lists, viewed counts, sync status, and either `view.pr` or `view.localContext`. |
| **G7** Filter pill | The clickable `filter: [u] all files` / `filter: [u] unviewed only` row in the pull request sidebar<sup>G13</sup> header that toggles whether already-viewed files are hidden from the file tree. |
| **G8** Full diff stream | A single read-only Neovim buffer (`ava-review://stream/...`) that renders every changed file's diff in the review in one continuous scroll, alongside inline review threads. |
| **G9** Linked pull request session (linked PR session) | A review tab attached to an open GitHub pull request, where reviewers can post both GitHub review drafts (`[github]`) and local-only agent threads<sup>G10</sup> (`[local]`). |
| **G10** Local-only agent thread (local agent thread) | A review comment thread stored only on the reviewer's machine (never sent to GitHub unless explicitly promoted), used to leave notes and instructions for a local coding agent. |
| **G11** Locked compose float (locked float) | A compose float<sup>G5</sup> whose destination cannot be changed (`allow_destination_toggle = false`), used for replies, comment edits, local-to-GitHub thread promotions, and comments on unpushed local-only worktree files<sup>G20</sup>. |
| **G12** PR conversation view | The read-only Neovim buffer showing the pull request's diff summary and top-level GitHub issue comments (or local notes during an unlinked local review<sup>G19</sup>). |
| **G13** PR sidebar (pull request sidebar) | The collapsible left-hand Neovim panel showing pull request metadata, viewed progress, sync status, comment mode<sup>G3</sup>, file filter, and the changed-file tree. |
| **G14** Read-only session | A review tab whose background `ava-review` process crashed twice mid-review (`session.is_read_only = true`), keeping open buffers viewable while blocking all mutations, including comment-mode changes, until reopened. |
| **G15** Review session | The per-tab Lua state table managed by `ava-review.session` that pairs one Neovim tab with its checked-out worktree, background `ava-review` process, sidebar panel, latest engine snapshot<sup>G6</sup> (`view`), and active comment destination<sup>G3</sup> (`compose_destination`). |
| **G16** Stepper (select step) | A follow-up floating picker screen shown after selecting a Command Palette<sup>G2</sup> entry that requires a parameter, such as choosing between GitHub and local modes for Switch Comment Mode<sup>G3</sup>. |
| **G17** Sync line | The row in the pull request sidebar<sup>G13</sup> header showing when the review last synced with GitHub (for example `synced 12s ago`), a sync error, or the `:AvaReview sync` hint in an unlinked local review<sup>G19</sup>. |
| **G18** Toast | A non-focusable, color-coded floating notification popup shown in the top-right corner of Neovim by `ava-review.notify` to report errors, warnings, info, or action confirmations. |
| **G19** Unlinked local session (unlinked local review) | A review started with `:AvaReview local` on a local git branch that is not yet attached to a GitHub pull request. Comments stay locked to `[local]` until `:AvaReview sync` finds and links an open pull request. |
| **G20** Unpushed local-only worktree file (unpushed file) | A file added or edited in the local checkout that is not part of the pull request's GitHub diff yet (`isLocalOnly = true`). Comments on these files stay locked to `[local]` because GitHub cannot anchor review comments to unpushed files. |

</small>
