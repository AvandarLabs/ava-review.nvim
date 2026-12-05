# Show Active Comment Mode Prominently and Add Standalone Mode Toggle Shortcut Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show the active comment mode (`[github]` or `[local]`) prominently in both the statusline and diff sidebar header, wire a standalone `g`-prefixed shortcut (`gm`, `<Plug>(ava-review-comment-mode)`) and `:AvaReview comment-mode [github | local]` command/palette entry, and refresh all indicators immediately when toggled inside or outside a compose box.

**Architecture:** Extract pure, dependency-free comment-mode helpers into `lua/ava-review/comments/mode.lua` (`is_unlinked_local_session`, `get_active_mode_from_session`, `build_badge_from_mode`, `toggle_mode_value`, `is_valid_mode`) shared across `ava-review.render.statusline`, `ava-review.render.panel`, `ava-review.views.panel`, `ava-review.comments.compose`, `ava-review.tui.context`, and `ava-review.session.comments`. Add a clickable `comments: [github] (gm)` / `comments: [local] (gm)` header pill in the sidebar panel, bind `keys.comment_mode = "gm"` across all review buffers (including tab-aware non-changed worktree files), register `"comment-mode"` (`Switch Comment Mode`) in `lua/ava-review/commands/schema/init.lua` (21 total `:AvaReview` subcommands), and trigger immediate sidebar + `:redrawstatus!` redraws on every mode change.

**Tech Stack:** Lua (Neovim 0.11+ headless specs via `nvim --headless -u NONE -i NONE -l` and `./scripts/test-lua.sh`), Markdown documentation, `just check`.

---

## File Structure

- **Create:** `lua/ava-review/comments/mode.lua` - pure, zero-dependency comment-mode resolution, badge formatting, toggling, and validation.
- **Create:** `tests/lua/comment_mode_spec.lua` - pure unit tests for `ava-review.comments.mode` and end-to-end integration tests for `gm`, `<C-g>` live refresh, sidebar pill click, `:AvaReview comment-mode`, locked-local and read-only handling, PR upgrade unlock, open compose sync, and tab-aware non-changed buffer binding.
- **Modify:** `lua/ava-review/render/statusline.lua` - include `[github]` or `[local]` comment-mode badge on all active review sessions while preserving zero-cost lazy startup and loading states.
- **Modify:** `lua/ava-review/render/panel/progress.lua` - add `M.add_comment_mode_pill_line` rendering `comments: [github] (gm)` / `comments: [local] (gm)` / `comments: [local]` with `AvaReviewThreadPublished` / `AvaReviewThreadLocal` / `AvaReviewMuted` highlights.
- **Modify:** `lua/ava-review/render/panel/init.lua` - render the comment-mode pill line directly above `filter:` and return `comment_mode_line`.
- **Modify:** `lua/ava-review/views/panel/init.lua` - pass `comment_mode` and `comment_mode_key` to `render.build` and store `panel.comment_mode_line`.
- **Modify:** `lua/ava-review/views/panel/keymaps.lua` - toggle comment mode on `<LeftMouse>` click on `panel.comment_mode_line`.
- **Modify:** `lua/ava-review/session/comments.lua` - add `refresh_comment_mode_ui`, `set_comment_mode`, `toggle_comment_mode`, `set_comment_mode_current`, and `toggle_comment_mode_current`.
- **Modify:** `lua/ava-review/session/open_local.lua` - run `pcall(vim.cmd, "redrawstatus!")` in `upgrade_local_session_to_pr`.
- **Modify:** `lua/ava-review/comments/compose/init.lua` - delegate unlinked-local detection and default mode lookup to `ava-review.comments.mode`.
- **Modify:** `lua/ava-review/comments/compose/editor.lua` - delegate badge/toggle helpers to `ava-review.comments.mode`, track `allow_destination_toggle` on `session.compose`, export `M.sync_destination`, and call `refresh_comment_mode_ui` from `flip_destination`.
- **Modify:** `lua/ava-review/init.lua` - add `comment_mode = "gm"` to `M.defaults.keys` and expose `M.bind_tab_aware_comment_mode_key`.
- **Modify:** `plugin/ava-review.lua` - register Normal-mode `<Plug>(ava-review-comment-mode)`.
- **Modify:** `lua/ava-review/keymaps.lua` - bind `keys.comment_mode` in `M.bind_session_keys` and add `M.bind_tab_aware_comment_mode_key`.
- **Modify:** `lua/ava-review/views/diff/init.lua` - bind tab-aware `comment_mode` key on non-changed worktree buffers in `M.reconcile`.
- **Modify:** `lua/ava-review/tui/context.lua` - include `comment_mode` in the runtime TUI context snapshot.
- **Modify:** `lua/ava-review/commands/schema/init.lua` - register `"comment-mode"` (`Switch Comment Mode`) right after `"comment"` (21 subcommands total).
- **Modify:** `lua/ava-review/commands/dispatch.lua` - support optional-arg `:AvaReview comment-mode [github | local]` and `<Plug>(ava-review-comment-mode)` action dispatch.
- **Modify:** `lua/ava-review/views/cheatsheet.lua` - add `configured.comment_mode` under `Review Session & Agent`.
- **Modify:** Existing Lua specs covering statusline, panel rendering/views, commands, palette, session shortcuts, cheatsheet, local review, session, and untrusted text.
- **Modify:** `AGENTS.md`, `README.md`, `docs/architecture.md`, `docs/decisions.md`.

---

### Task 1: Add pure `ava-review.comments.mode` module and statusline comment-mode badge

**Files:**
- Create: `lua/ava-review/comments/mode.lua`
- Modify: `lua/ava-review/render/statusline.lua:1-66`
- Create: `tests/lua/comment_mode_spec.lua`
- Modify: `tests/lua/statusline_spec.lua:1-145`

- [ ] **Step 1: Write failing unit tests in `tests/lua/comment_mode_spec.lua` and `tests/lua/statusline_spec.lua`**

Create `tests/lua/comment_mode_spec.lua` with initial pure unit tests for `ava-review.comments.mode`:
```lua
-- Unit and integration specs for active comment mode resolution, UI indicators
-- (statusline + diff sidebar header), `gm` / `:AvaReview comment-mode`, and `<C-g>` sync.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local comment_mode = require("ava-review.comments.mode")

local function test_pure_comment_mode_helpers()
    assert(comment_mode.is_valid_mode("github") == true, "github is valid")
    assert(comment_mode.is_valid_mode("local") == true, "local is valid")
    assert(comment_mode.is_valid_mode("other") == false, "other is invalid")
    assert(comment_mode.is_valid_mode(nil) == false, "nil is invalid")

    assert(comment_mode.build_badge_from_mode("github") == "[github]", "github badge")
    assert(comment_mode.build_badge_from_mode("local") == "[local]", "local badge")
    assert(comment_mode.build_badge_from_mode(nil) == "[github]", "nil defaults to [github]")

    assert(comment_mode.toggle_mode_value("github") == "local", "github toggles to local")
    assert(comment_mode.toggle_mode_value("local") == "github", "local toggles to github")
    assert(comment_mode.toggle_mode_value(nil) == "local", "nil toggles from default github to local")

    assert(comment_mode.is_unlinked_local_session(nil) == false, "nil is not unlinked local")
    assert(comment_mode.is_unlinked_local_session({}) == false, "empty table is not unlinked local")
    assert(
        comment_mode.is_unlinked_local_session({ number = 7, mode = "pr", view = { pr = { number = 7 } } }) == false,
        "linked PR is not unlinked local"
    )
    assert(
        comment_mode.is_unlinked_local_session({ mode = "local", view = { localContext = { branch = "feat/x" } } }) == true,
        "local mode without pr is unlinked local"
    )
    assert(
        comment_mode.is_unlinked_local_session({ mode = "local", view = { pr = { number = 7 } } }) == false,
        "session with view.pr is linked even if mode field has not updated yet"
    )
    assert(
        comment_mode.is_unlinked_local_session({ view = { localContext = { branch = "feat/x" } } }) == true,
        "session without number and with localContext is unlinked local"
    )

    assert(comment_mode.get_active_mode_from_session(nil) == "github", "nil defaults to github")
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", view = { pr = { number = 7 } } }) == "github",
        "linked PR defaults to github"
    )
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", compose_destination = "local", view = { pr = { number = 7 } } }) == "local",
        "linked PR respects sticky local compose_destination"
    )
    assert(
        comment_mode.get_active_mode_from_session({ number = 7, mode = "pr", compose_destination = "github", view = { pr = { number = 7 } } }) == "github",
        "linked PR respects sticky github compose_destination"
    )
    assert(
        comment_mode.get_active_mode_from_session({ mode = "local", compose_destination = "github", view = { localContext = { branch = "feat/x" } } }) == "local",
        "unlinked local session always resolves to local"
    )
end

test_pure_comment_mode_helpers()

print("comment_mode_spec: ok")
```

Update `tests/lua/statusline_spec.lua` so active sessions assert `[github]` or `[local]` immediately after the prefix (and `[read-only]`):
- `dirty_ahead_line == "PR #7 · [github] · dirty ↑2 · 1/3 viewed · 2 drafts · 1 local"`
- Add a sticky local PR test asserting `"PR #7 · [local] · dirty ↑2 · 1/3 viewed · 2 drafts · 1 local"`
- `behind_line == "PR #12 · [github] · ↓1 · 2/2 viewed"`
- `dirty_diverged_line == "PR #12 · [github] · dirty ↑3 ↓1 · 0/1 viewed"`
- `read_only_failed_line == "PR #9 · [read-only] · [github] · 1/2 viewed · sync!"`
- `view_read_only_line == "PR #9 · [read-only] · [github] · 0/1 viewed"`
- `safe_line == "PR #42 · [github] · 1/1 viewed"`
- Add an unlinked local session test asserting `"LOCAL feat/x · [local] · 1/2 viewed"` even if `compose_destination = "github"`.
- `ava-review.statusline() == "PR #7 · [github] · 1/2 viewed"` and flipping `current_session.compose_destination = "local"` yields `"PR #7 · [local] · 1/2 viewed"`.
- Keep loading state assertions unchanged (`"PR #7 · Loading…"` and `"PR #7 · [read-only] · Loading…"`).

- [ ] **Step 2: Run the failing tests**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/comment_mode_spec.lua`
Expected: FAIL with `module 'jpr.comments.mode' not found`.

Run: `nvim --headless -u NONE -i NONE -l tests/lua/statusline_spec.lua`
Expected: FAIL on `dirty_ahead_line` missing `[github]`.

- [ ] **Step 3: Implement `lua/ava-review/comments/mode.lua` and update `lua/ava-review/render/statusline.lua`**

Create `lua/ava-review/comments/mode.lua`:
```lua
-- Pure comment-mode resolution, badge formatting, toggling, and validation.
-- Dependency-free so `ava-review.render.statusline` stays O(1) without loading
-- session or compose modules.
local M = {}

--- Returns whether `mode` is a supported comment destination (`"github"` or `"local"`).
function M.is_valid_mode(mode)
    return mode == "github" or mode == "local"
end

--- Formats comment mode `mode` (`"local"` or `"github"`) as its concise badge
--- (`"[local]"` or `"[github]"`).
function M.build_badge_from_mode(mode)
    return mode == "local" and "[local]" or "[github]"
end

--- Returns the opposite comment mode (`"local"` <-> `"github"`).
function M.toggle_mode_value(mode)
    return mode == "local" and "github" or "local"
end

--- Returns whether `session` is an unlinked local worktree review (no linked PR),
--- where GitHub comments are unavailable and comment mode stays locked to `"local"`.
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

--- Returns the effective active default comment mode (`"local"` or `"github"`)
--- for `session`. Unlinked local sessions always resolve to `"local"`.
function M.get_active_mode_from_session(session)
    if M.is_unlinked_local_session(session) then
        return "local"
    end
    if type(session) == "table" and session.compose_destination == "local" then
        return "local"
    end
    return "github"
end

return M
```

Update `lua/ava-review/render/statusline.lua`:
- Require `local comment_mode = require("ava-review.comments.mode")`.
- After the `Loading…` early return (line 44), append:
```lua
    local active_mode = comment_mode.get_active_mode_from_session(session)
    segments[#segments + 1] = comment_mode.build_badge_from_mode(active_mode)
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/comment_mode_spec.lua && nvim --headless -u NONE -i NONE -l tests/lua/statusline_spec.lua`
Expected: `comment_mode_spec: ok` and `statusline_spec: ok`.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/comments/mode.lua lua/ava-review/render/statusline.lua tests/lua/comment_mode_spec.lua tests/lua/statusline_spec.lua
git commit -m "feat(statusline): add pure comment mode helper and statusline badge"
```

---

### Task 2: Surface clickable comment-mode pill in the PR diff sidebar header

**Files:**
- Modify: `lua/ava-review/render/panel/progress.lua:1-113`
- Modify: `lua/ava-review/render/panel/init.lua:38-108`
- Modify: `lua/ava-review/views/panel/init.lua:166-217`
- Modify: `lua/ava-review/views/panel/keymaps.lua:87-105`
- Modify: `tests/lua/panel_render_spec/header_and_badges.lua`
- Modify: `tests/lua/panel_render_spec/tree_and_filter.lua`
- Modify: `tests/lua/panel_view_spec/basics.lua`
- Modify: `tests/lua/panel_view_spec/navigation_and_mouse.lua`
- Modify: `tests/lua/panel_view_spec/comments_and_filter.lua`
- Modify: `tests/lua/session_spec.lua`
- Modify: `tests/lua/untrusted_text_spec.lua`
- Modify: `tests/lua/local_review_spec.lua:108-178`

- [ ] **Step 1: Update panel render & view specs to assert the new `comments:` header pill and shifted row indices**

- In `tests/lua/panel_render_spec/header_and_badges.lua`:
  - Assert `built.lines` includes `"comments: [github] (gm)"` on line 5 right above `"filter: [u] all files"` on line 6, `built.comment_mode_line == 5`, `built.filter_line == 6`, `built.summary_line == 8`, `built.conversation_line == 9`, `paths` shifted by +1, `selectable_lines == { 8, 9, 10, 11, 12, 13, 14 }`, `built.rows[5] == nil`, `built.rows[6] == nil`.
  - Assert highlights include `AvaReviewThreadPublished` on `"[github]"` and `AvaReviewMuted` on `"comments: "` and `" (gm)"`.
  - Add dedicated unit assertions testing:
    - `opts = { comment_mode = "local" }` renders `"comments: [local] (gm)"` with `"[local]"` highlighted in `AvaReviewThreadLocal`.
    - `opts = { comment_mode = "github", comment_mode_key = "gM" }` renders `"comments: [github] (gM)"`.
    - `opts = { comment_mode = "local", comment_mode_key = false }` renders `"comments: [local]"` with no key suffix.
  - Shift remaining line assertions (`zero_counts`, `multi_line`, `clean_built`, `dirty_built`, `badges_built`, `modified_spans`) by +1.
- In `tests/lua/panel_render_spec/tree_and_filter.lua`:
  - Include `"comments: [github] (gm)"` in `collapsed.lines` and `unviewed_only.lines`, and shift row indices (`+1`).
- In `tests/lua/panel_view_spec/{basics,navigation_and_mouse,comments_and_filter}.lua`, `tests/lua/session_spec.lua`, `tests/lua/untrusted_text_spec.lua`:
  - Shift hardcoded panel line numbers by `+1` (`8 -> 9`, `9 -> 10`, `10 -> 11`, `11 -> 12`, `12 -> 13`, `13 -> 14`, and in `untrusted_text_spec.lua`: `8 + index -> 9 + index`, `9 -> 10`).
- In `tests/lua/local_review_spec.lua`:
  - Assert `built_local.lines[5] == "comments: [local]"`, `built_local.lines[6] == "filter: [u] all files"`, `built_local.lines[8] == "  📄 Diff summary"`, `built_local.lines[9] == "  💬 Local Notes"`, and check that no file row (`built_local.paths`) contains `"[local]"`.
  - Assert `built_linked.lines[5] == "comments: [github] (gm)"`, `built_linked.lines[6] == "filter: [u] all files"`, `built_linked.lines[8] == "  📄 Diff summary"`, `built_linked.lines[9] == "  💬 Conversation"`.
  - Update `local_session` statusline expectation to `"LOCAL feat/x · [local] · dirty ↑1 · 1/2 viewed · 2 local"` and `upgrade_session` statusline expectation to `"PR #7 · [read-only] · [github] · 1/2 viewed"`.

- [ ] **Step 2: Run `panel_render_spec.lua` to confirm failure**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/panel_render_spec.lua`
Expected: FAIL on missing `"comments: [github] (gm)"` line.

- [ ] **Step 3: Implement the sidebar header comment-mode pill and click handler**

In `lua/ava-review/render/panel/progress.lua`:
- Require `local comment_mode = require("ava-review.comments.mode")` and `local header = require("ava-review.render.panel.header")`.
- Add `local COMMENT_MODE_PREFIX = "comments: "`.
- Add `M.add_comment_mode_pill_line(content, active_mode, toggle_key, is_unlinked_local)`:
```lua
--- Appends the clickable active comment-mode pill line to `content` and returns
--- its 1-based line number.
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

In `lua/ava-review/render/panel/init.lua`:
- Pass `comment_mode` and `comment_mode_key` (defaulting to `"gm"` when omitted/`nil`) into `render_panel_header`:
```lua
local function render_panel_header(content, view, now, options)
    local pr = view.pr
    local local_ctx = type(view.localContext) == "table" and view.localContext or nil
    local is_unlinked_local = pr == nil and local_ctx ~= nil
    if pr then
        header.add_fitted_line(content, ("#%d %s"):format(pr.number, pr.title or ""), "AvaReviewTitle", options.width)
    elseif local_ctx then
        header.add_fitted_line(content, ("LOCAL %s vs %s"):format(local_ctx.branch or "", local_ctx.baseRef or ""), "AvaReviewTitle", options.width)
    else
        header.add_fitted_line(content, "Loading pull request…", "AvaReviewTitle", options.width)
    end
    for _, branch_line in ipairs(header.build_branch_detail_lines(pr, local_ctx, options.checkout_branch)) do
        header.add_fitted_line(content, branch_line, "AvaReviewMuted", options.width)
    end
    progress.add_progress_bar_line(content, view)
    content.add_line(header.build_counts_text(view), "AvaReviewMuted")
    if is_unlinked_local then
        content.add_line("local only · :AvaReview sync to link PR", "AvaReviewMuted")
    else
        content.add_line(header.sync_text(view.sync, now))
    end
    local comment_mode_line = progress.add_comment_mode_pill_line(
        content,
        options.comment_mode,
        options.comment_mode_key,
        is_unlinked_local
    )
    local filter_line = progress.add_filter_pill_line(content, options.hide_viewed)
    return is_unlinked_local, comment_mode_line, filter_line
end
```
- Return `comment_mode_line = comment_mode_line` in `M.build`.

In `lua/ava-review/views/panel/init.lua`:
- Require `local comment_mode = require("ava-review.comments.mode")`.
- Store `panel.comment_mode_line = built.comment_mode_line` in `apply_panel_buffer`.
- In `M.render(session, view)`, pass:
```lua
    local configured_keys = require("ava-review").config.keys
    local comment_mode_key = (type(configured_keys) == "table" and configured_keys.comment_mode) or false
    local built = render.build(effective_view, os.time(), {
        collapsed_dirs = collapsed_dirs,
        width = width,
        checkout_branch = cached_checkout_branch(session),
        hide_viewed = session.panel_hide_viewed == true,
        comment_mode = comment_mode.get_active_mode_from_session(session),
        comment_mode_key = comment_mode_key,
    })
```

In `lua/ava-review/views/panel/keymaps.lua`:
- In `handle_left_click`, handle `click.line == panel.comment_mode_line`:
```lua
    if click.line == panel.comment_mode_line then
        return require("ava-review.session").toggle_comment_mode(session)
    end
```

- [ ] **Step 4: Run affected Lua specs to verify pass**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/panel_render_spec.lua \
  && nvim --headless -u NONE -i NONE -l tests/lua/panel_view_spec.lua \
  && nvim --headless -u NONE -i NONE -l tests/lua/session_spec.lua \
  && nvim --headless -u NONE -i NONE -l tests/lua/untrusted_text_spec.lua \
  && nvim --headless -u NONE -i NONE -l tests/lua/local_review_spec.lua
```
Expected: All 5 specs print `: ok`.

- [ ] **Step 5: Commit**

```bash
git add lua/ava-review/render/panel/progress.lua lua/ava-review/render/panel/init.lua lua/ava-review/views/panel/init.lua lua/ava-review/views/panel/keymaps.lua tests/lua/panel_render_spec/ tests/lua/panel_view_spec/ tests/lua/session_spec.lua tests/lua/untrusted_text_spec.lua tests/lua/local_review_spec.lua
git commit -m "feat(panel): show clickable active comment mode pill in sidebar header"
```

---

### Task 3: Wire `gm` shortcut, `:AvaReview comment-mode` schema/dispatch, session toggle, compose live refresh, and cheatsheet

**Files:**
- Modify: `lua/ava-review/init.lua:51-68`, `114-128`
- Modify: `plugin/ava-review.lua:33-66`
- Modify: `lua/ava-review/keymaps.lua:85-128`
- Modify: `lua/ava-review/views/diff/init.lua:263-273`
- Modify: `lua/ava-review/tui/context.lua:100-130`
- Modify: `lua/ava-review/commands/schema/init.lua:1-374`
- Modify: `lua/ava-review/commands/dispatch.lua:1-277`
- Modify: `lua/ava-review/session/comments.lua:1-258`
- Modify: `lua/ava-review/session/open_local.lua:164-175`
- Modify: `lua/ava-review/comments/compose/init.lua:1-90`
- Modify: `lua/ava-review/comments/compose/editor.lua:1-202`, `266-310`
- Modify: `lua/ava-review/views/cheatsheet.lua:88-103`
- Modify: `tests/lua/comment_mode_spec.lua`
- Modify: `tests/lua/command_spec/surface.lua`
- Modify: `tests/lua/command_spec/dispatch.lua`
- Modify: `tests/lua/palette_and_open_picker_spec/palette.lua`
- Modify: `tests/lua/palette_and_open_picker_spec/filtering.lua`
- Modify: `tests/lua/palette_and_open_picker_spec/session_integration.lua`
- Modify: `tests/lua/session_shortcuts_spec.lua`
- Modify: `tests/lua/cheatsheet_spec.lua`
- Modify: `tests/lua/local_review_spec.lua:52-56`

- [ ] **Step 1: Write failing tests across `comment_mode_spec.lua` and existing command/palette/shortcut/cheatsheet specs**

Expand `tests/lua/comment_mode_spec.lua` with full integration tests covering:
1. Linked PR session:
   - Initial statusline contains `[github]`, sidebar header shows `comments: [github] (gm)`.
   - Pressing `gm` outside compose (e.g. in diff stream and in sidebar panel) toggles `session.compose_destination` to `"local"`, immediately updates statusline to `[local]` and sidebar header to `comments: [local] (gm)`, emits `comment mode: [local]` notification, and makes subsequent `gc` and `gp` open `[local] ...` compose floats.
   - Pressing `gm` again switches back to `[github]`, updates statusline + sidebar immediately, and makes subsequent `gc` open `[github] ...`.
   - Clicking `panel.comment_mode_line` with `<LeftMouse>` toggles `[github]` <-> `[local]` and updates sidebar + statusline immediately.
   - Inside an open compose float, pressing `<C-g>` in Normal mode and Insert mode persists `session.compose_destination` AND immediately updates both sidebar header (`comments: [local] (gm)` <-> `comments: [github] (gm)`) and statusline (`[local]` <-> `[github]`) even before closing the float; subsequent `gc` opens with that persisted mode.
   - `:AvaReview comment-mode` (no arg) toggles mode; `:AvaReview comment-mode local` / `:AvaReview comment-mode github` sets mode directly; invoking `:AvaReview comment-mode local` while a toggleable compose float is open updates its border title and `compose.origin` immediately; `:AvaReview comment-mode invalid` emits an error; `:AvaReview comment-mode local extra` emits too many arguments error.
   - Custom key override (`setup({ keys = { comment_mode = "gM" } })`) updates the sidebar header pill to `comments: [github] (gM)`, and disabling (`setup({ keys = { comment_mode = false } })`) omits the `(gm)` hint (`comments: [github]`) while keeping `<Plug>(ava-review-comment-mode)` defined.
   - Non-changed worktree file in the review tab gets tab-aware `gm` mapping that toggles comment mode inside the review tab and falls through outside review tabs.
2. Unlinked local session:
   - Statusline shows `LOCAL ... · [local] · ...`, sidebar header shows `comments: [local]` (no `(gm)` suffix).
   - Pressing `gm`, clicking `panel.comment_mode_line`, or running `:AvaReview comment-mode github` emits clear locked-local info feedback (`comment mode is locked to [local] in local review`) and keeps mode `"local"`.
   - Running `:AvaReview comment-mode local` succeeds without mutating `session.compose_destination`.
   - Upgrading the session to a linked PR via `session.show` unlocks `[github]` and updates both sidebar header (`comments: [github] (gm)`) and statusline (`PR #7 · [github] · ...`).
3. Read-only crashed session:
   - `gm` and `:AvaReview comment-mode` report read-only and do not mutate `session.compose_destination`.

Update existing specs:
- `tests/lua/local_review_spec.lua`: update expected subcommand count from `20` to `21`.
- `tests/lua/command_spec/surface.lua`:
  - Add `"comment-mode"` right after `"comment"` in expected `ava-review.complete("", "Jpr ")` and `ava-review.complete("c", "Jpr c")` (and visual-range `c` completion).
  - Add completion assertions for `:AvaReview comment-mode ` (`{ "github", "local" }`) and `:AvaReview comment-mode l` (`{ "local" }`).
  - Assert `ava-review.config.keys.comment_mode == "gm"`, `<Plug>(ava-review-comment-mode)` exists in Normal mode and not Visual mode, and `buf_has_map(key_buf, "n", "gm")`.
- `tests/lua/command_spec/dispatch.lua`:
  - Stub `toggle_comment_mode_current` and `set_comment_mode_current`, test `ava-review.command({ "comment-mode" })`, `ava-review.command({ "comment-mode", "local" })`, `ava-review.command({ "comment-mode", "github" })`, `ava-review.action("comment_mode")`, invalid arg error, and extra arg error.
- `tests/lua/palette_and_open_picker_spec/palette.lua`:
  - Update `#specs == 21`, assert `comment-mode` spec (`label == "Switch Comment Mode"`, `requires_session == true`), bump `select_palette_command` loop bound to `30`, test `comment-mode` stepper smart default (preselects `[local]` when `compose_destination == nil`/`"github"` and `[github]` when `compose_destination == "local"`), and test direct `:AvaReview comment-mode local` + invalid value rejection.
- `tests/lua/palette_and_open_picker_spec/filtering.lua`:
  - Include `"comment-mode"` in linked PR visible command IDs, assert `"comment-mode"` is hidden in unlinked local review and read-only crashed sessions, and bump `select_palette_command` loop bound to `30`.
- `tests/lua/palette_and_open_picker_spec/session_integration.lua`:
  - Bump `select_agent_from_palette` loop bound to `30`.
- `tests/lua/session_shortcuts_spec.lua`:
  - Assert `gm = "<Plug>(ava-review-comment-mode)"` across panel, stream, diff, base, and conversation buffers; test pressing `gm` dispatches `toggle_comment_mode_current`; test custom/disabled `comment_mode` overrides and `<Plug>(ava-review-comment-mode)` retention.
- `tests/lua/cheatsheet_spec.lua`:
  - Add `"gm"` and `"Toggle default comment mode"` to `EXPECTED_DEFAULT_ITEMS`, and verify custom/disabled `comment_mode` rendering.

- [ ] **Step 2: Run the failing specs**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/comment_mode_spec.lua \
  || nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
```
Expected: FAIL because `comment_mode` key, `<Plug>(ava-review-comment-mode)`, `:AvaReview comment-mode`, and session toggle handlers do not exist yet.

- [ ] **Step 3: Implement session toggle, keymaps, `<Plug>`, schema, dispatch, compose refresh, and cheatsheet**

1. **`lua/ava-review/init.lua`**:
   - Add `comment_mode = "gm"` to `M.defaults.keys`.
   - Add `M.bind_tab_aware_comment_mode_key(buf)` delegating to `keymaps.bind_tab_aware_comment_mode_key(M.config, buf)`.
2. **`plugin/ava-review.lua`**:
   - Register:
```lua
vim.keymap.set("n", "<Plug>(ava-review-comment-mode)", function()
    require("ava-review").action("comment_mode")
end, { desc = "Toggle default comment mode between GitHub and local" })
```
3. **`lua/ava-review/keymaps.lua`**:
   - In `M.bind_session_keys(config, buf)`, bind `keys.comment_mode` to `"<Plug>(ava-review-comment-mode)"` with desc `"Toggle default comment mode (github / local)"`.
   - Add `M.bind_tab_aware_comment_mode_key(config, buf)` calling `bind_tab_aware_key`.
4. **`lua/ava-review/views/diff/init.lua`**:
   - In `M.reconcile(session)`, call `require("ava-review").bind_tab_aware_comment_mode_key(buf)` for non-changed worktree buffers.
5. **`lua/ava-review/tui/context.lua`**:
   - Require `local comment_mode = require("ava-review.comments.mode")`.
   - Add `comment_mode = current_session ~= nil and comment_mode.get_active_mode_from_session(current_session) or nil` to the context table.
6. **`lua/ava-review/commands/schema/init.lua`**:
   - Update comments from `20` to `21`.
   - Add `create_comment_mode_command_spec()`:
```lua
local function create_comment_mode_command_spec()
    return {
        id = "comment-mode",
        label = "Switch Comment Mode",
        help = "Choose whether new comments default to GitHub review drafts or local agent threads.",
        requires_session = true,
        when = predicates.is_live_linked_pr_session,
        steps = {
            {
                id = "mode",
                label = "Default Comment Mode",
                help = "Pick whether new review comments default to GitHub or local agent threads.",
                kind = "select",
                default = function(_answers, context)
                    return (context and context.comment_mode == "local") and "github" or "local"
                end,
                options = {
                    { value = "github", label = "GitHub Comments", badge = "[github]", help = "Open new comment boxes targeting GitHub review drafts or PR comments." },
                    { value = "local", label = "Local Agent Comments", badge = "[local]", help = "Open new comment boxes targeting local-only threads for the coding agent." },
                },
            },
        },
        execute = function(answers)
            session_module().set_comment_mode_current(answers.mode)
        end,
    }
end
```
   - Insert `create_comment_mode_command_spec()` immediately after `create_comment_command_spec()` in `M.create_command_specs()`.
7. **`lua/ava-review/commands/dispatch.lua`**:
   - Add `["comment-mode"] = true` to `OPTIONAL_ARG_SUBCOMMANDS`.
   - In `dispatch_optional_arg_subcommand`:
```lua
    if subcommand == "comment-mode" then
        if argument == nil or argument == "" then
            return session.toggle_comment_mode_current()
        end
        return dispatch_validated_arg(jpr, "comment-mode", argument, "comment mode", session.set_comment_mode_current)
    end
```
   - In `M.action`, add `comment_mode = session.toggle_comment_mode_current` to `dispatch`.
8. **`lua/ava-review/session/comments.lua`**:
   - Require `local comment_mode = require("ava-review.comments.mode")`.
   - Add `LOCKED_LOCAL_MODE_MESSAGE = "comment mode is locked to [local] in local review (no linked PR); run :AvaReview sync once a PR is open"`.
   - Implement `refresh_comment_mode_ui(session)`, `set_session_comment_mode(session_mod, session, target_mode)`, and `toggle_session_comment_mode(session_mod, session)` (each <= 45 lines):
```lua
local function refresh_comment_mode_ui(session)
    if type(session) == "table" and session.panel ~= nil then
        require("ava-review.views.panel").render(session, session.view or {})
    end
    pcall(vim.cmd, "redrawstatus!")
end

local function set_session_comment_mode(session_mod, session, target_mode)
    if not comment_mode.is_valid_mode(target_mode) then
        jpr().error(("invalid comment mode %q; expected github or local"):format(tostring(target_mode)))
        return false
    end
    if session.is_read_only then
        session_mod.report_read_only(session)
        return false
    end
    if comment_mode.is_unlinked_local_session(session) then
        if target_mode == "github" then
            jpr().info(LOCKED_LOCAL_MODE_MESSAGE)
            return false
        end
        refresh_comment_mode_ui(session)
        jpr().info("comment mode: [local]")
        return true
    end
    session.compose_destination = target_mode
    if session.compose ~= nil then
        require("ava-review.comments.compose.editor").sync_destination(session, target_mode)
    end
    refresh_comment_mode_ui(session)
    jpr().success(("comment mode: %s"):format(comment_mode.build_badge_from_mode(target_mode)))
    return true
end

local function toggle_session_comment_mode(session_mod, session)
    if session.is_read_only then
        session_mod.report_read_only(session)
        return false
    end
    if comment_mode.is_unlinked_local_session(session) then
        jpr().info(LOCKED_LOCAL_MODE_MESSAGE)
        return false
    end
    local current_mode = comment_mode.get_active_mode_from_session(session)
    return set_session_comment_mode(session_mod, session, comment_mode.toggle_mode_value(current_mode))
end
```
   - Attach `refresh_comment_mode_ui`, `set_comment_mode`, `toggle_comment_mode`, `set_comment_mode_current`, and `toggle_comment_mode_current` onto `session_mod`.
9. **`lua/ava-review/session/open_local.lua`**:
   - In `upgrade_local_session_to_pr`, add `pcall(vim.cmd, "redrawstatus!")`.
10. **`lua/ava-review/comments/compose/init.lua` & `lua/ava-review/comments/compose/editor.lua`**:
   - In `compose/init.lua`, use `comment_mode.is_unlinked_local_session(session)` and `comment_mode.get_active_mode_from_session(session)`.
   - In `compose/editor.lua`:
     - Require `local comment_mode = require("ava-review.comments.mode")`.
     - Implement `M.build_badge_from_origin(origin)` via `comment_mode.build_badge_from_mode(origin)`.
     - Store `allow_destination_toggle = opts.allow_destination_toggle == true` on `compose`.
     - Export `M.sync_destination(session, origin)` which updates `compose.origin` and the floating window border title when `compose` is open, valid, and `compose.allow_destination_toggle == true`.
     - In `flip_destination(session, compose)`, flip `compose.origin = comment_mode.toggle_mode_value(compose.origin)`, set `session.compose_destination = compose.origin`, update window title, and call `session_mod.refresh_comment_mode_ui(session)` when available.
11. **`lua/ava-review/views/cheatsheet.lua`**:
   - Add `create_key_entry_from_binding(configured.comment_mode, "Toggle default comment mode ([github] / [local], or click sidebar pill)")` to `create_session_and_agent_section_from_keys`.

- [ ] **Step 4: Run the full Lua test suite**

Run: `./scripts/test-lua.sh`
Expected: Every spec under `tests/lua/*_spec.lua` exits 0, including `comment_mode_spec.lua`, `shortcut_conventions_spec.lua`, `palette_and_open_picker_spec.lua`, `command_spec.lua`, `session_shortcuts_spec.lua`, `cheatsheet_spec.lua`, `compose_spec.lua`, `panel_render_spec.lua`, `panel_view_spec.lua`, `statusline_spec.lua`, and `local_review_spec.lua`.

- [ ] **Step 5: Commit**

```bash
git add lua/ plugin/ tests/
git commit -m "feat(comments): add gm mode toggle, :AvaReview comment-mode command, and live UI sync"
```

---

### Task 4: Update documentation and run full `just check`

**Files:**
- Modify: `AGENTS.md`
- Modify: `README.md`
- Modify: `docs/architecture.md`
- Modify: `docs/decisions.md`

- [ ] **Step 1: Update `AGENTS.md`, `README.md`, `docs/architecture.md`, and `docs/decisions.md`**

- `AGENTS.md`: include `gm` in the Tier 1 `g`-prefix example list.
- `README.md`:
  - Add `comment_mode = "gm",` to the `opts.keys` example.
  - Add `:AvaReview comment-mode [github \| local]` (default key: `gm`) to the Commands table.
  - Document the clickable `comments: [github] (gm)` / `comments: [local] (gm)` sidebar header pill alongside the progress bar and filter pill.
  - Add `gm` / `<Plug>(ava-review-comment-mode)` to the review-wide shortcuts table.
  - Update the Statusline example (`PR #42 · [github] · dirty ↑1 · 3/8 viewed · 2 drafts · 1 local`).
- `docs/architecture.md`:
  - Add `ava-review.comments.mode` (`lua/ava-review/comments/mode.lua`) to the Neovim plugin module table.
  - Update rows for `plugin/ava-review.lua`, `ava-review`, `ava-review.keymaps`, `ava-review.commands.schema` (21 subcommands, mentioning `comment-mode`), `ava-review.tui.context`, `ava-review.render.panel`, `ava-review.render.statusline`, `ava-review.views.panel`, `ava-review.views.cheatsheet`, `ava-review.comments.compose`, `ava-review.session`, and `Tests` (adding `tests/lua/comment_mode_spec.lua`).
- `docs/decisions.md`:
  - Include `gm` in the Four-tier Neovim shortcut convention list.
  - Append `## Active comment mode visibility and standalone toggle` (Decision / Why / Consequences / Revisit when).

- [ ] **Step 2: Run full `just check`**

Run: `just check`
Expected: `cargo fmt --check`, `cargo clippy`, `cargo test --workspace --all-features`, and `./scripts/test-lua.sh` all exit 0 with zero warnings or errors.

- [ ] **Step 3: Commit**

```bash
git add AGENTS.md README.md docs/architecture.md docs/decisions.md
git commit -m "docs: document active comment mode indicators, gm shortcut, and :AvaReview comment-mode"
```
