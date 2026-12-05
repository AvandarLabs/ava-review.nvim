# Shorten Comment Box Mode Badges (`[github]` and `[local]`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Shorten all comment compose box mode badges to concise lowercase `[github]` and `[local]` prefixes across new comments, `<C-g>` destination flips, replies, edits, and local-thread promotions, with matching Lua tests and documentation.

**Architecture:** Centralize pure mode-badge and title builders in `lua/ava-review/comments/compose/editor.lua` (`build_badge_from_origin`, `build_title_from_anchor`, `build_reply_title_from_origin`, `build_edit_title_from_origin`, `build_promote_title_from_anchor`), and update `lua/ava-review/comments/compose/init.lua` to resolve thread/message origin through a single local `is_local_thread` helper and delegate all title formatting to `editor.lua`. Keep `flip_destination`, RPC methods/payloads, keybindings, footer text, and Rust crates untouched.

**Tech Stack:** Lua (Neovim 0.11+ headless specs via `nvim --headless -u NONE -i NONE -l` and `./scripts/test-lua.sh`), Markdown documentation, `just check`.

---

## File Structure

- **Modify:** `lua/ava-review/comments/compose/editor.lua` - add `M.build_badge_from_origin`, `M.build_reply_title_from_origin`, `M.build_edit_title_from_origin`, and `M.build_promote_title_from_anchor`; update `M.build_title_from_anchor` to use `M.build_badge_from_origin`.
- **Modify:** `lua/ava-review/comments/compose/init.lua` - add local `is_local_thread(thread)` helper; delegate `open_reply`, `open_edit`, and `open_promote` titles to `editor.lua` and remove the obsolete `draftCount > 0` reply-badge override.
- **Modify:** `tests/lua/compose_spec.lua` - update `find_compose_win` to match `"[github]"`.
- **Modify:** `tests/lua/compose_spec/basic_and_suggestions.lua` - add unit assertions for all pure badge/title builders and update new-comment window title assertions to `[github] README.md:2` and `[github] PR Conversation`.
- **Modify:** `tests/lua/compose_spec/reply_edit_and_origins.lua` - update reply, edit, destination flip, sticky local, file/range local, promote, and local-only lock assertions to `[github]` / `[local]` titles.
- **Modify:** `tests/lua/local_review_spec.lua` - assert unlinked local session compose window title includes `[local] src/a.rs:1`.
- **Modify:** `tests/lua/popup_spec.lua` and `tests/lua/popup_spec/multi_thread.lua` - update reply and edit compose floating-window lookups and title assertions to `[local] Reply`, `[github] Reply`, and `[github] Edit`.
- **Modify:** `tests/lua/conversation_view_spec/render_and_compose.lua` and `tests/lua/conversation_view_spec/actions.lua` - update compose floating-window lookups and title assertions to `[github]`, `[local] PR Conversation`, `[local] Reply`, and `[github] Promote · PR Conversation`.
- **Modify:** `tests/lua/panel_view_spec/comments_and_filter.lua` - update compose floating-window lookup from `"GitHub"` to `"[github]"`.
- **Modify:** `README.md` and `docs/architecture.md` - document the concise `[github]` and `[local]` compose float mode badges and pure title builders.

---

### Task 1: Replace compose box titles with `[github]` and `[local]` badges via pure builders

High-risk: no

**Files:**
- Modify: `tests/lua/compose_spec.lua:50-54`
- Modify: `tests/lua/compose_spec/basic_and_suggestions.lua:10-53`
- Modify: `tests/lua/compose_spec/reply_edit_and_origins.lua:10-206`
- Modify: `tests/lua/local_review_spec.lua:184-191`
- Modify: `tests/lua/popup_spec.lua:212-216`
- Modify: `tests/lua/popup_spec/multi_thread.lua:203-224`
- Modify: `tests/lua/conversation_view_spec/render_and_compose.lua:164-198`
- Modify: `tests/lua/conversation_view_spec/actions.lua:254-272`
- Modify: `tests/lua/panel_view_spec/comments_and_filter.lua:35-38`, `75-77`
- Modify: `lua/ava-review/comments/compose/editor.lua:90-99`
- Modify: `lua/ava-review/comments/compose/init.lua:90-191`

- [ ] **Step 1: Write failing unit tests and update compose title assertions across Lua specs**

In `tests/lua/compose_spec.lua`, update `find_compose_win`:
```lua
    find_compose_win = function()
        return helpers.find_floating_win("[github]")
    end,
```

In `tests/lua/compose_spec/basic_and_suggestions.lua`, add direct unit assertions for the pure title builders at the top of the function before opening windows, and update the two new-comment title assertions:
```lua
    -- 0. Pure badge and title builders format concise [github] and [local] prefixes.
    local editor = require("ava-review.comments.compose.editor")
    local file_anchor = { file = "README.md", kind = "file", side = "RIGHT" }
    local range_anchor = { file = "README.md", kind = "range", side = "RIGHT", start = 1, ["end"] = 3 }
    local pr_title_anchor = { kind = "pr", side = "RIGHT" }
    assert(editor.build_badge_from_origin("github") == "[github]", "github origin badge")
    assert(editor.build_badge_from_origin("local") == "[local]", "local origin badge")
    assert(editor.build_badge_from_origin(nil) == "[github]", "nil origin defaults to [github]")
    assert(editor.build_title_from_anchor(line_anchor, "github") == "[github] README.md:2", "line github title")
    assert(editor.build_title_from_anchor(line_anchor, "local") == "[local] README.md:2", "line local title")
    assert(editor.build_title_from_anchor(file_anchor, "github") == "[github] README.md", "file github title")
    assert(editor.build_title_from_anchor(range_anchor, "local") == "[local] README.md:1-3", "range local title")
    assert(editor.build_title_from_anchor(pr_title_anchor, "github") == "[github] PR Conversation", "pr github title")
    assert(editor.build_title_from_anchor(pr_title_anchor, "local") == "[local] PR Conversation", "pr local title")
    assert(editor.build_reply_title_from_origin("github") == "[github] Reply", "github reply title")
    assert(editor.build_reply_title_from_origin("local") == "[local] Reply", "local reply title")
    assert(editor.build_edit_title_from_origin("github") == "[github] Edit", "github edit title")
    assert(editor.build_edit_title_from_origin("local") == "[local] Edit", "local edit title")
    assert(editor.build_promote_title_from_anchor(line_anchor) == "[github] Promote · README.md:2", "line promote title")
    assert(editor.build_promote_title_from_anchor(pr_title_anchor) == "[github] Promote · PR Conversation", "pr promote title")
```
And update lines 21 and 46-51:
```lua
    assert(helpers.win_title(compose_win):find("[github] README.md:2", 1, true) ~= nil, helpers.win_title(compose_win))
```
```lua
    -- PR conversation anchor title uses [github] PR Conversation.
    local pr_anchor = { kind = "pr", side = "RIGHT" }
    compose.open_new(review, pr_anchor, { suggest = false })
    local pr_compose_win = find_compose_win()
    assert(pr_compose_win ~= nil, "PR compose window opened")
    assert(helpers.win_title(pr_compose_win):find("[github] PR Conversation", 1, true) ~= nil, helpers.win_title(pr_compose_win))
```

In `tests/lua/compose_spec/reply_edit_and_origins.lua`, update all title lookups and assertions:
- Section 5 (`open_reply`): both `draftCount = 0` and `draftCount = 2` assert `"[github] Reply"`.
- Section 6 (`open_edit`): assert `"[github] Edit"`.
- Section 6b (`<C-g>` flips, sticky local, insert-mode `<C-g>`, file/range local):
  - Default open: `"[github] README.md:2"`
  - After `<C-g>`: `"[local] README.md:2"`
  - Re-opened sticky local: `helpers.find_floating_win("[local]")` and `"[local] README.md:2"`
  - Insert-mode `<C-g>`: `helpers.find_floating_win("[local]")` then `"[github] README.md:2"`
  - Local file comment: `helpers.find_floating_win("[local]")` and `"[local] README.md"`
  - Local range comment: `helpers.find_floating_win("[local]")` and `"[local] README.md:1-3"`
- Section 6c (`open_promote`):
  - Line anchor: `"[github] Promote · README.md:2"`
  - PR anchor: `"[github] Promote · PR Conversation"`
- Section 6d (local reply and edit):
  - Local reply: `helpers.find_floating_win("[local] Reply")` and `"[local] Reply"`
  - Local edit (missing sync & `vim.NIL` sync): `helpers.find_floating_win("[local] Edit")` and `"[local] Edit"`
- Section 6e (local-only file lock):
  - `helpers.find_floating_win("[local]")` and `"[local] unpushed.lua:1"` before and after `<C-g>`.

In `tests/lua/local_review_spec.lua`, add title check after line 187:
```lua
helpers.eq(helpers.win_title(compose_session.compose.win):find("[local] src/a.rs:1", 1, true) ~= nil, true, "local compose title")
```

In `tests/lua/popup_spec.lua`, update lines 213-214:
```lua
    local reply_win = helpers.find_floating_win("[local] Reply")
    assert(reply_win ~= nil and vim.api.nvim_win_is_valid(reply_win), "r on local thread opens [local] Reply")
```

In `tests/lua/popup_spec/multi_thread.lua`, update lines 204-205 and 221-222:
```lua
    local compose_reply_win = helpers.find_floating_win("[github] Reply")
    assert(compose_reply_win ~= nil and helpers.win_title(compose_reply_win):find("[github] Reply", 1, true) ~= nil, "r opens Reply compose")
```
```lua
    local compose_edit_win = helpers.find_floating_win("[github] Edit")
    assert(compose_edit_win ~= nil and helpers.win_title(compose_edit_win):find("[github] Edit", 1, true) ~= nil, "e opens Edit compose")
```

In `tests/lua/conversation_view_spec/render_and_compose.lua`, update lines 165, 189, and 196:
```lua
local pr_compose_win = helpers.find_floating_win("[github]")
```
```lua
-- 3b. Pressing c, flipping destination to [local] with <C-g>, and saving with <C-s> sends origin = "local".
...
assert(helpers.win_title(pr_toggle_win):find("[local] PR Conversation", 1, true) ~= nil, helpers.win_title(pr_toggle_win))
```

In `tests/lua/conversation_view_spec/actions.lua`, update lines 255-256 and 269-270:
```lua
local local_reply_win = helpers.find_floating_win("[local] Reply")
assert(local_reply_win ~= nil and vim.api.nvim_win_is_valid(local_reply_win), "r opens [local] Reply compose")
```
```lua
assert(promote_win ~= nil and vim.api.nvim_win_is_valid(promote_win), "p opens [github] Promote compose")
assert(helpers.win_title(promote_win):find("[github] Promote · PR Conversation", 1, true) ~= nil, helpers.win_title(promote_win))
```

In `tests/lua/panel_view_spec/comments_and_filter.lua`, update lines 36 and 76:
```lua
    local compose_win = helpers.find_floating_win("[github]")
```
```lua
assert(helpers.find_floating_win("[github]") == nil, "gc on a directory opens no compose window")
```

- [ ] **Step 2: Run updated specs to verify RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/compose_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/local_review_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/popup_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/panel_view_spec.lua
```
Expected: All five FAIL because `editor.build_badge_from_origin` is `nil` and compose windows still show the legacy `[GitHub draft]` / `[Local → agent]` / `[Local reply]` / `[Edit GitHub comment]` titles.

- [ ] **Step 3: Implement pure badge/title builders in `editor.lua` and wire `init.lua`**

In `lua/ava-review/comments/compose/editor.lua`, replace `M.build_title_from_anchor` (lines 90-98) with:
```lua
--- Formats a compose destination `origin` (`"local"` or `"github"`) into its short mode badge.
function M.build_badge_from_origin(origin)
    return origin == "local" and "[local]" or "[github]"
end

--- Builds the compose float title for `anchor` and destination `origin`.
function M.build_title_from_anchor(anchor, origin)
    return M.build_badge_from_origin(origin) .. " " .. M.build_location_from_anchor(anchor)
end

--- Builds the compose float title for replying to a thread with `origin`.
function M.build_reply_title_from_origin(origin)
    return M.build_badge_from_origin(origin) .. " Reply"
end

--- Builds the compose float title for editing a comment with `origin`.
function M.build_edit_title_from_origin(origin)
    return M.build_badge_from_origin(origin) .. " Edit"
end

--- Builds the compose float title for promoting a local thread at `anchor` to GitHub.
function M.build_promote_title_from_anchor(anchor)
    return M.build_badge_from_origin("github") .. " Promote · " .. M.build_location_from_anchor(anchor)
end
```

In `lua/ava-review/comments/compose/init.lua`, add a local `is_local_thread` helper next to `is_unlinked_local_session`:
```lua
local function is_local_thread(thread)
    return type(thread) == "table" and (thread.origin == "local" or thread.kind == "local")
end
```
Update `M.open_reply`:
```lua
    local origin = is_local_thread(thread) and "local" or "github"
    local thread_id = thread.threadId or thread.id
    local open_reply_editor
    open_reply_editor = function(initial_text)
        editor.open(session, {
            title = editor.build_reply_title_from_origin(origin),
```
Update `M.open_edit`:
```lua
    local is_local = is_local_thread(thread) or message.sync == nil or message.sync == vim.NIL
    local title = editor.build_edit_title_from_origin(is_local and "local" or "github")
```
Update `M.open_promote`:
```lua
        editor.open(session, {
            title = editor.build_promote_title_from_anchor(thread.anchor),
```

- [ ] **Step 4: Run updated specs to verify GREEN**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/compose_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/local_review_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/popup_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/panel_view_spec.lua
```
Expected: All five print `...: ok` and exit 0.

- [ ] **Step 5: Commit Task 1**

```bash
git add lua/ava-review/comments/compose/editor.lua lua/ava-review/comments/compose/init.lua \
  tests/lua/compose_spec.lua tests/lua/compose_spec/basic_and_suggestions.lua \
  tests/lua/compose_spec/reply_edit_and_origins.lua tests/lua/local_review_spec.lua \
  tests/lua/popup_spec.lua tests/lua/popup_spec/multi_thread.lua \
  tests/lua/conversation_view_spec/render_and_compose.lua \
  tests/lua/conversation_view_spec/actions.lua \
  tests/lua/panel_view_spec/comments_and_filter.lua
git commit -m "feat(compose): shorten comment box mode badges to [github] and [local]"
```

---

### Task 2: Update active documentation and run full workspace verification

High-risk: no

**Files:**
- Modify: `README.md:198-203`
- Modify: `docs/architecture.md:375`

- [ ] **Step 1: Update `README.md` and `docs/architecture.md`**

In `README.md`, update the Compose float bullet (lines 198-203) to mention the `[github]` / `[local]` title badges:
```markdown
- **Compose float**: titled with a `[github]` or `[local]` mode badge; `<C-s>`
  (normal/insert) save/submit to the active target (`github` or `local`),
  `<C-g>` (normal/insert) flip target between `[github]` and `[local]`
  (remembered per session), `<M-s>` (normal/insert) submit once to the
  alternate target, `<C-g>s` (insert) insert a `suggestion` fence pre-filled
  from the anchored lines, `<C-x><C-o>` (or `nvim-cmp` source `ava_review_mentions`)
  for `@mention` completion, `q` or `<Esc>` (normal) cancel.
```

In `docs/architecture.md`, update the `ava-review.comments.compose` row (line 375) to note the `[github]` / `[local]` title badges and pure title builders in `editor.lua`:
```markdown
| `ava-review.comments.compose` (`lua/ava-review/comments/compose/`: `init.lua`, `editor.lua`) | Floating markdown compose buffer titled with concise `[github]` or `[local]` mode badges (via pure badge and title builders in `editor.lua`) for new comments, replies (docking `ava-review.comments.reply_history` above the reply box when the thread has messages, with `<Tab>`/`<C-w>k` pane switching and shared cancel/submit/wipeout teardown), edits, local-thread promotion (`open_promote`), `<C-g>` target switching (`github` vs `local`), `<M-s>` alternate-target submit, local-only destination lock (locks target to `local` and disables GitHub switching on local-only worktree files), and `<C-g>s` suggestion fences (`<C-s>` submits, `q`/`<Esc>` cancels) |
```

- [ ] **Step 2: Verify zero stale compose badge strings remain in live code, tests, or active docs**

Run:
```bash
rg -n "Local → agent|Local -> agent|\[GitHub draft\]|\[GitHub comment\]|\[GitHub reply\]|\[Local reply\]|\[Edit local comment\]|\[Edit GitHub comment\]|\[Promote → GitHub\]|\[Promote -> GitHub\]" crates/ lua/ plugin/ tests/ README.md AGENTS.md docs/architecture.md docs/decisions.md docs/protocol.md docs/skills.md docs/rules/ || true
```
Expected: No matches.

- [ ] **Step 3: Run full `just check`**

Run: `just check`
Expected: Formatting check, clippy, Rust tests, and all Lua specs pass with exit code 0.

- [ ] **Step 4: Commit Task 2**

```bash
git add README.md docs/architecture.md
git commit -m "docs: document [github] and [local] compose box mode badges"
```
