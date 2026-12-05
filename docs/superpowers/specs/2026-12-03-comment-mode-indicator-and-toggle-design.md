# Show Active Comment Mode Prominently and Add Standalone Mode Toggle Shortcut Design

## Intent and Why

Reviewers in `ava-review.nvim` create two kinds of comments from the same `gc`, `gC`, `gf`, `gp`, and `c` entrypoints: GitHub review drafts/comments (`github`) and local agent threads (`local`). Although `session.compose_destination` already remembers the last toggled destination when `<C-g>` is pressed inside a compose float, the active default mode is invisible when no compose box is open. Reviewers cannot tell at a glance whether pressing `gc` will open `[github]` or `[local]`, cannot toggle the mode without first opening a comment float, and do not see immediate feedback in the statusline or sidebar when toggling inside a compose box.

`JPR-5` builds directly on `JPR-7`'s concise `[github]` and `[local]` badge grammar and `JPR-6`'s four-tier shortcut convention to make the active comment mode permanently visible across review UI surfaces, provide a standalone `g`-prefixed shortcut (`gm`) and matching `:AvaReview comment-mode` command/palette entry, and ensure every toggle updates all indicators immediately.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Surface the active comment mode badge (`[github]` or `[local]`) prominently in both `require("ava-review").statusline()` and a dedicated clickable pill in the PR diff sidebar header (`comments: [github] (gm)` / `comments: [local] (gm)`).
  - Centralize pure comment-mode resolution, badge formatting, toggling, and validation in `lua/ava-review/comments/mode.lua` with zero heavy dependencies so `ava-review.render.statusline` remains O(1) and never eagerly loads `ava-review.session`.
  - Keep comment mode sticky per review session: toggling via `<C-g>` inside a compose box persists `session.compose_destination` and immediately refreshes both the sidebar header and statusline (`:redrawstatus!`).
  - Add standalone `g`-prefixed shortcut `gm` (`M.defaults.keys.comment_mode = "gm"`, `<Plug>(ava-review-comment-mode)`) bound across all review buffers (changed diffs, split base buffers, deleted diffs, stream, sidebar panel, conversation, and tab-aware non-changed worktree buffers), plus clickable `<LeftMouse>` support on the sidebar header pill.
  - Add `:AvaReview comment-mode [github | local]` registered in `lua/ava-review/commands/schema/init.lua` (`Switch Comment Mode [comment-mode]`, hidden in Command Palette when read-only or unlinked local, smart preselected opposite mode, full non-interactive argument and completion parity).
  - Respect locked-local sessions (unlinked `:AvaReview local` reviews with no linked PR) and read-only crashed sessions with clear user feedback.
  - Update cheatsheet (`:AvaReview keys`), `AGENTS.md`, `README.md`, `docs/architecture.md`, `docs/decisions.md`, and Lua specs, with `just check` green.
- **Non-Goals:**
  - Persisting `compose_destination` to disk (`local.json` or `stdpath("state")`): active comment mode is session memory (resetting to `github` in a new PR review, or `local` in an unlinked local review).
  - Changing JSON-RPC protocol methods, Rust crates (`crates/review-*`, `crates/ava-review`), or CLI `ava-review` subcommands (`PROTOCOL_VERSION` stays `13`).
  - Changing `<M-s>` one-shot alternate-destination submission semantics (it continues submitting to the opposite destination without changing sticky `session.compose_destination`).
  - Allowing GitHub comments on unpushed local-only files inside a linked PR (`isLocalOnly == true` files still lock individual compose floats to `[local]`, while `gm` continues toggling the session's default comment mode).
- **Anti-Goals:**
  - Appending the comment mode badge to the sidebar counts line (`dirty · ↑2 ↓0 · viewed 1/3 ...`), which already exceeds 44 columns and clips on narrow sidebars.
  - Making `ava-review.render.statusline` require `ava-review.session` or `ava-review.comments.compose`, which would break zero-cost lazy startup.
  - Adding an unapproved `<leader>` shortcut or bare single-key editor mapping that violates the four-tier convention in `AGENTS.md`.
  - Leaving stale UI indicators after toggling inside a compose box (`<C-g>`) or outside (`gm` / `:AvaReview comment-mode` / sidebar pill click).

## Approaches Considered

1. **Statusline `[github]`/`[local]` badge + dedicated clickable sidebar header pill + `gm` / `:AvaReview comment-mode [github | local]` + pure `ava-review.comments.mode` helper (Chosen):**
   - Mirrors the active comment mode in both `require("ava-review").statusline()` (right after `PR #N` / `LOCAL <branch>` and optional `[read-only]`) and a dedicated sidebar header line (`comments: [github] (gm)` / `comments: [local] (gm)`, or `comments: [local]` in unlinked local mode) right above `filter: [u] ...`.
   - Keeps the indicator visible even for users who have not wired `require("ava-review").statusline()` into lualine, fits cleanly inside narrow 26-column sidebars, and allows one-click toggling via `<LeftMouse>` just like `filter: [u]`.
   - Follows the exact pattern of `:AvaReview toggle [unified | split]` for `:AvaReview comment-mode [github | local]` and Tier 1 `gm` (`<Plug>(ava-review-comment-mode)`), which `tests/lua/shortcut_conventions_spec.lua` already anticipates.
2. **Statusline-only indicator without a diff sidebar header pill:**
   - Avoids shifting sidebar header line indices in existing tests, but reviewers who do not configure `require("ava-review").statusline()` would have zero persistent visibility of the active comment mode when no compose box is open.
3. **Append comment mode onto the existing sidebar `filter:` or counts line:**
   - Avoids adding one line to the sidebar header, but `filter: [u] unviewed only` (25 columns) plus ` · comments: [github]` (46 columns) and the counts line (`dirty · ↑2 ↓0 · viewed ...`) already overflow the default 44-column sidebar width (`wrap = false`), clipping the badge and conflating two independent mouse click targets on one line.

## Component Design

### 1. Pure Comment Mode Module (`lua/ava-review/comments/mode.lua`)

Create a tiny, dependency-free pure module serving as the single source of truth across statusline, panel rendering, compose, TUI context, and session actions:

- `M.is_unlinked_local_session(session)`: returns `true` when `session` is a table without a linked `view.pr` table and either `session.mode == "local"` or (`type(session.number) ~= "number"` and `type(session.view.localContext) == "table"`).
- `M.get_active_mode_from_session(session)`: returns `"local"` when `M.is_unlinked_local_session(session)` or `type(session) == "table" and session.compose_destination == "local"`; otherwise `"github"`.
- `M.build_badge_from_mode(mode)`: returns `"[local]"` when `mode == "local"`, otherwise `"[github]"`.
- `M.toggle_mode_value(mode)`: returns `"github"` when `mode == "local"`, otherwise `"local"`.
- `M.is_valid_mode(mode)`: returns `mode == "github" or mode == "local"`.

### 2. Statusline Indicator (`lua/ava-review/render/statusline.lua`)

- Require `ava-review.comments.mode` (pure, zero session/editor dependencies so `ava-review.statusline()` preserves its zero-cost lazy startup guarantee).
- Keep loading states unchanged (`PR #7 · Loading…` and `PR #7 · [read-only] · Loading…`).
- For every active review session (once `view.pr` or `view.localContext` is present), append `comment_mode.build_badge_from_mode(comment_mode.get_active_mode_from_session(session))` immediately after the session prefix (and optional `[read-only]`):
  - Linked PR default: `PR #7 · [github] · dirty ↑2 · 1/3 viewed · 2 drafts · 1 local`
  - Linked PR toggled local: `PR #7 · [local] · dirty ↑2 · 1/3 viewed · 2 drafts · 1 local`
  - Linked PR read-only: `PR #9 · [read-only] · [github] · 1/2 viewed · sync!`
  - Unlinked local review: `LOCAL feat/x · [local] · dirty ↑1 · 1/2 viewed · 2 local`

### 3. Diff Sidebar Header Pill (`lua/ava-review/render/panel/` and `lua/ava-review/views/panel/`)

- **`lua/ava-review/render/panel/progress.lua`**:
  - Add `M.add_comment_mode_pill_line(content, active_mode, toggle_key, is_unlinked_local)` right beside `M.add_filter_pill_line`:
    - Resolves `effective_mode` (`"local"` when `is_unlinked_local` or `active_mode == "local"`, else `"github"`).
    - Formats `comments: [github] (gm)` or `comments: [local] (gm)` when `not is_unlinked_local` and `toggle_key` is a non-empty string (sanitized to one line via `header.one_line`); omits the `(key)` suffix when `is_unlinked_local` is true or `toggle_key` is `false` / `""`.
    - Highlights `comments: ` with `AvaReviewMuted`, `[github]` with `AvaReviewThreadPublished` (linked to `DiagnosticInfo`) or `[local]` with `AvaReviewThreadLocal` (linked to `DiagnosticHint`), and optional ` (<key>)` with `AvaReviewMuted`.
    - Returns its 1-based line number without adding it to `rows`, `paths`, or `selectable_lines`.
- **`lua/ava-review/render/panel/init.lua`**:
  - Accept `opts.comment_mode` (default `nil` -> `"github"`, or `"local"` for unlinked local views) and `opts.comment_mode_key` (default `"gm"` when omitted/`nil`; `false` or `""` disables the key hint; custom string renders that binding).
  - Render the comment-mode pill line directly beneath the sync status line and directly above the `filter:` pill line.
  - Return `comment_mode_line` alongside `filter_line`, `summary_line`, and `conversation_line`.
- **`lua/ava-review/views/panel/init.lua` & `lua/ava-review/views/panel/keymaps.lua`**:
  - Pass `comment_mode = comment_mode.get_active_mode_from_session(session)` and `comment_mode_key = (type(keys) == "table" and keys.comment_mode) or false` into `render.build`.
  - Store `panel.comment_mode_line = built.comment_mode_line` in `apply_panel_buffer`.
  - In `handle_left_click`, check `click.line == panel.comment_mode_line` before `panel.filter_line` and call `require("ava-review.session").toggle_comment_mode(session)`.

### 4. Session Comment-Mode Commands and Immediate UI Refresh (`lua/ava-review/session/comments.lua`, `lua/ava-review/session/open_local.lua`, `lua/ava-review/comments/compose/`)

- **`lua/ava-review/session/comments.lua`**:
  - `session.refresh_comment_mode_ui(session)`: re-renders `session`'s sidebar panel when open (`require("ava-review.views.panel").render(session, session.view or {})`) and runs `pcall(vim.cmd, "redrawstatus!")` so statuslines across all windows/tabs update immediately (including while a floating compose window has focus).
  - `session.set_comment_mode(session, target_mode)`:
    - Rejects invalid modes with `ava-review.error(("invalid comment mode %q; expected github or local"):format(tostring(target_mode)))`.
    - Calls `session_mod.report_read_only(session)` when `session.is_read_only` is true.
    - In an unlinked local session (`comment_mode.is_unlinked_local_session(session)`):
      - When `target_mode == "github"`, emits `ava-review.info("comment mode is locked to [local] in local review (no linked PR); run :AvaReview sync once a PR is open")` without mutating `session.compose_destination` and returns `false`.
      - When `target_mode == "local"`, leaves `session.compose_destination` untouched (so linking a PR later cleanly defaults to `[github]`), refreshes UI, emits `ava-review.info("comment mode: [local]")`, and returns `true`.
    - In a linked PR session: sets `session.compose_destination = target_mode`, synchronizes any open toggleable compose float via `editor.sync_destination(session, target_mode)`, calls `session_mod.refresh_comment_mode_ui(session)`, emits `ava-review.success(("comment mode: %s"):format(comment_mode.build_badge_from_mode(target_mode)))`, and returns `true`.
  - `session.toggle_comment_mode(session)`:
    - Checks `session.is_read_only` -> `report_read_only`.
    - Checks `comment_mode.is_unlinked_local_session(session)` -> emits the locked-local info toast and returns `false`.
    - Otherwise computes `comment_mode.toggle_mode_value(comment_mode.get_active_mode_from_session(session))` and delegates to `session.set_comment_mode`.
  - `session.toggle_comment_mode_current()` and `session.set_comment_mode_current(mode)`: wrap the session methods with `with_current_session`.
- **`lua/ava-review/session/open_local.lua`**:
  - In `upgrade_local_session_to_pr`, invoke `pcall(vim.cmd, "redrawstatus!")` so the statusline immediately reflects the transition from `LOCAL ... · [local]` to `PR #N · [github]`.
- **`lua/ava-review/comments/compose/init.lua` & `lua/ava-review/comments/compose/editor.lua`**:
  - Delegate unlinked-local detection, badge formatting, and origin toggling to `ava-review.comments.mode` (keeping `editor.build_badge_from_origin(origin)` exported for existing callers and tests).
  - Record `allow_destination_toggle = opts.allow_destination_toggle == true` on `session.compose`.
  - Export `editor.sync_destination(session, origin)` to update `compose.origin` and the floating border title when an open toggleable compose window exists.
  - Update `flip_destination(session, compose)` (`<C-g>` in Normal and Insert mode) to call `session_mod.refresh_comment_mode_ui(session)` immediately after persisting `session.compose_destination = compose.origin` and updating the float border title.

### 5. Keybinding, `<Plug>`, Command Palette Schema, and Cheatsheet

- **`lua/ava-review/init.lua`**: add `comment_mode = "gm"` to `M.defaults.keys` and expose `M.bind_tab_aware_comment_mode_key(buf)`.
- **`plugin/ava-review.lua`**: define Normal-mode `<Plug>(ava-review-comment-mode)` invoking `require("ava-review").action("comment_mode")`.
- **`lua/ava-review/keymaps.lua`**:
  - Bind `keys.comment_mode` to `<Plug>(ava-review-comment-mode)` in `M.bind_session_keys(config, buf)` so `gm` works in diff buffers, split base buffers, deleted diff buffers, diff stream, sidebar panel, and PR conversation.
  - Add `M.bind_tab_aware_comment_mode_key(config, buf)` and invoke it alongside the other tab-aware keys for non-changed worktree buffers in `lua/ava-review/views/diff/init.lua`.
- **`lua/ava-review/tui/context.lua`**: expose `comment_mode = current_session ~= nil and comment_mode.get_active_mode_from_session(current_session) or nil`.
- **`lua/ava-review/commands/schema/init.lua`**: register `"comment-mode"` right after `"comment"` (21 total `:AvaReview` subcommands):
  - `label = "Switch Comment Mode"`
  - `help = "Choose whether new comments default to GitHub review drafts or local agent threads."`
  - `requires_session = true`, `when = predicates.is_live_linked_pr_session`
  - Single `select` step `id = "mode"` preselecting the opposite of `context.comment_mode` (`github` <-> `local`) with `[github]` (`GitHub Comments`) and `[local]` (`Local Agent Comments`) options.
  - `execute` calls `session_module().set_comment_mode_current(answers.mode)`.
- **`lua/ava-review/commands/dispatch.lua`**:
  - Add `["comment-mode"] = true` to `OPTIONAL_ARG_SUBCOMMANDS` (bare `:AvaReview comment-mode` calls `session.toggle_comment_mode_current()`; `:AvaReview comment-mode github|local` validates via schema options and calls `session.set_comment_mode_current(mode)`).
  - Add `comment_mode = session.toggle_comment_mode_current` to `M.action`'s dispatch table.
- **`lua/ava-review/views/cheatsheet.lua`**:
  - Add `configured.comment_mode` (`"Toggle default comment mode ([github] / [local], or click sidebar pill)"`) under `Review Session & Agent`, reflecting custom overrides and `(disabled)` when set to `false`.

## Testing Strategy

Follow red/green TDD across unit and integration Lua specs:

1. **New `tests/lua/comment_mode_spec.lua`:**
   - Pure unit tests for `ava-review.comments.mode` (`is_unlinked_local_session`, `get_active_mode_from_session`, `build_badge_from_mode`, `toggle_mode_value`, `is_valid_mode`).
   - Integration tests covering:
     - `gm` toggling `[github]` <-> `[local]` outside compose, updating statusline and sidebar header pill immediately, and making subsequent `gc` / `gp` open with the toggled mode.
     - `<C-g>` inside a compose float (Normal and Insert mode) updating `session.compose_destination`, sidebar header pill, and statusline immediately, and persisting across subsequent comments.
     - Clicking the sidebar header `comments:` pill (`<LeftMouse>` on `panel.comment_mode_line`) toggling comment mode.
     - `:AvaReview comment-mode` (bare toggle), `:AvaReview comment-mode local`, `:AvaReview comment-mode github`, invalid arg error, extra arg error, and live sync into an open toggleable compose window.
     - Unlinked local review session: locked to `[local]`, `gm` / `:AvaReview comment-mode github` / pill click report locked-local feedback without changing mode; upgrading to a linked PR unlocks `[github]` and updates sidebar/statusline.
     - Read-only session: `gm` / `:AvaReview comment-mode` report read-only without mutating mode.
     - Tab-aware `gm` binding on non-changed worktree buffers.
2. **Existing spec updates:**
   - `tests/lua/statusline_spec.lua`: update active-session expectations to include `[github]` / `[local]` and test sticky local override and unlinked local lock.
   - `tests/lua/panel_render_spec/header_and_badges.lua` & `tree_and_filter.lua`: assert the new `comments: [github] (gm)` / `comments: [local] (gm)` / custom key / disabled key / unlinked local header pill lines, highlights (`AvaReviewThreadPublished`, `AvaReviewThreadLocal`, `AvaReviewMuted`), and shifted line indices (`+1`).
   - `tests/lua/panel_view_spec/{basics,navigation_and_mouse,comments_and_filter}.lua`, `tests/lua/session_spec.lua`, `tests/lua/untrusted_text_spec.lua`: update shifted panel row indices (`+1`).
   - `tests/lua/local_review_spec.lua`: update subcommand count (`21`), local statusline (`LOCAL feat/x · [local] · ...`), local panel header (`comments: [local]` while file rows still omit redundant `[local]`), and upgraded statusline (`PR #7 · [read-only] · [github] · 1/2 viewed`).
   - `tests/lua/command_spec/{surface,dispatch}.lua`: assert `comment-mode` completion, `:AvaReview comment-mode <Tab>` completions `{ "github", "local" }`, `<Plug>(ava-review-comment-mode)` Normal-only registration, `gm` buffer binding, and direct dispatch.
   - `tests/lua/palette_and_open_picker_spec/{palette,filtering,session_integration}.lua`: update spec count (`21`), executable palette lists (`comment-mode` visible in live linked PR, hidden in unlinked local and read-only), smart preselected opposite mode in stepper, and loop bounds (`> 21`).
   - `tests/lua/session_shortcuts_spec.lua`, `tests/lua/cheatsheet_spec.lua`, `tests/lua/shortcut_conventions_spec.lua`: verify `gm` across all review surfaces, custom/disabled `comment_mode` overrides, cheatsheet rendering, and four-tier shortcut convention parity.

## Documentation Alignment

- `AGENTS.md`: include `gm` in the Tier 1 `g`-prefix example list.
- `README.md`: add `comment_mode = "gm"` to `opts.keys`, `:AvaReview comment-mode [github | local]` to Commands, `gm` / `<Plug>(ava-review-comment-mode)` to review-wide shortcuts, the clickable `comments: [github] (gm)` sidebar header pill, and `[github]` in the Statusline example.
- `docs/architecture.md`: add `ava-review.comments.mode`, update `plugin/ava-review.lua`, `ava-review`, `ava-review.keymaps`, `ava-review.commands.schema` (21 subcommands), `ava-review.tui.context`, `ava-review.render.panel`, `ava-review.render.statusline`, `ava-review.views.panel`, `ava-review.views.cheatsheet`, `ava-review.comments.compose`, `ava-review.session`, and `Tests`.
- `docs/decisions.md`: update the Four-tier Neovim shortcut convention list (`gm`) and record the active comment-mode visibility and standalone toggle decision.
