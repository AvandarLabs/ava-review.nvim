# Shorten Comment Compose Box Mode Badges to `[github]` and `[local]`

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>12</td><td>Insertions (+)</td><td>132</td></tr>
> <tr><td>Added</td><td>0</td><td>Deletions (-)</td><td>68</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+64</td></tr>
> </table>

</small>

## 1. Purpose

Opening a floating comment compose box in `ava-review.nvim` showed verbose, inconsistently cased badges in its top border: `[Local → agent]`, `[GitHub draft]`, and `[GitHub comment]` for new comments, `[Local reply] Reply`, `[GitHub reply] Reply`, and `[GitHub draft] Reply` for replies, `[Edit local comment]` and `[Edit GitHub comment]` for edits, and `[Promote → GitHub]` when promoting a local thread<sup>G4</sup>. Those titles repeated words on replies, clashed with the lowercase `[local]` badges already used in the sidebar and thread popups<sup>G9</sup>, and spent horizontal border space on prose rather than the target mode and location.

This change:

- Replaces all compose float<sup>G2</sup> destination badges with concise lowercase `[github]` and `[local]` prefixes across new comments, flips, replies, edits, and promotions.
- Centralizes compose badge and title formatting into one shared set of pure builders.
- Reuses the shared local-thread predicate in compose reply and edit entrypoints instead of duplicating origin checks inline.
- Adds unit tests for the pure title builders, tightens Lua compose specs to exact title equality, and updates the user and architecture docs.

## 2. Background technical context

```text
lua/ava-review/
├── comments/popup/
│   └── actions.lua
├── render/threads/
│   └── init.lua
└── views/conversation/
    └── actions.lua
```

<small>

| Unit | What it is |
| --- | --- |
| `lua/ava-review/comments/popup/actions.lua` | Dispatches single-key thread popup<sup>G9</sup> actions (`r` reply, `e` edit, `p` promote) into `lua/ava-review/comments/compose/init.lua`. |
| `lua/ava-review/render/threads/init.lua` | Pure thread rendering facade that exports `is_local_thread(thread)` for every view checking whether a thread is a local thread<sup>G4</sup>. |
| `lua/ava-review/views/conversation/actions.lua` | Dispatches PR conversation view<sup>G7</sup> actions (`c` new PR comment, `r` reply, `e` edit, `p` promote) into `lua/ava-review/comments/compose/init.lua`. |

</small>

## 3. Shape of the solution

Every compose float<sup>G2</sup> in `ava-review.nvim` now derives its top border title through five pure builders in `lua/ava-review/comments/compose/editor.lua`, all backed by one badge formatter:

**File: `lua/ava-review/comments/compose/editor.lua`**

```lua {2,6,10,14,18}
function M.build_badge_from_origin(origin)
    return origin == "local" and "[local]" or "[github]"
end

function M.build_title_from_anchor(anchor, origin)
    return M.build_badge_from_origin(origin) .. " " .. M.build_location_from_anchor(anchor)
end

function M.build_reply_title_from_origin(origin)
    return M.build_badge_from_origin(origin) .. " Reply"
end

function M.build_edit_title_from_origin(origin)
    return M.build_badge_from_origin(origin) .. " Edit"
end

function M.build_promote_title_from_anchor(anchor)
    return M.build_badge_from_origin("github") .. " Promote · " .. M.build_location_from_anchor(anchor)
end
```

`build_badge_from_origin` maps `"local"` to `"[local]"` and defaults `"github"` or `nil` to `"[github]"`. `build_title_from_anchor` joins that badge with `build_location_from_anchor(anchor)` (such as `README.md:2`, `README.md:1-3`, `README.md`, or `PR Conversation`) for any comment anchor<sup>G1</sup>. Because `flip_destination` in `lua/ava-review/comments/compose/editor.lua` already calls `M.build_title_from_anchor(compose.anchor, compose.origin)` when the reviewer presses `<C-g>` in Normal or Insert mode, toggling destination updates the border live between `[github] <location>` and `[local] <location>` while persisting the session's sticky comment destination (`session.compose_destination`) as before.

In `lua/ava-review/comments/compose/init.lua`, `open_reply`, `open_edit`, and `open_promote` delegate title formatting to `editor.lua` and reuse `render_threads.is_local_thread` from `lua/ava-review/render/threads/init.lua`. Neither `lua/ava-review/comments/popup/actions.lua` nor `lua/ava-review/views/conversation/actions.lua` passes custom titles when invoking those entrypoints, so updating `init.lua` and `editor.lua` updates every compose box opened from diff buffers, the diff stream<sup>G3</sup>, the thread popup<sup>G9</sup>, the PR sidebar panel<sup>G8</sup>, and the PR conversation view<sup>G7</sup>:

**File: `lua/ava-review/comments/compose/init.lua`**

```lua {3,7,15-16,24}
function M.open_reply(session, thread)
    ...
    local origin = render_threads.is_local_thread(thread) and "local" or "github"
    ...
    open_reply_editor = function(initial_text)
        editor.open(session, {
            title = editor.build_reply_title_from_origin(origin),
            ...
        })
    end
end

function M.open_edit(session, message, thread)
    ...
    local is_local = render_threads.is_local_thread(thread) or message.sync == nil or message.sync == vim.NIL
    local title = editor.build_edit_title_from_origin(is_local and "local" or "github")
    ...
end

function M.open_promote(session, thread)
    ...
    open_promote_editor = function(body_text)
        editor.open(session, {
            title = editor.build_promote_title_from_anchor(thread.anchor),
            ...
        })
    end
end
```

Removing the `session.view.draftCount > 0` check from `open_reply` changes only the border title string: the Rust engine still decides whether a GitHub reply posts immediately over REST or joins an active pending review<sup>G6</sup> via GraphQL. In `open_edit`, checking `message.sync == nil or message.sync == vim.NIL` alongside `render_threads.is_local_thread(thread)` preserves local detection even when a caller omits `thread`. Unlinked local sessions<sup>G10</sup> and local-only worktree files<sup>G5</sup> still lock `origin` to `"local"` and disable `<C-g>`, so their compose floats<sup>G2</sup> always open with `[local] <location>`.

In the Lua test suite, `tests/lua/compose_spec/basic_and_suggestions.lua` adds `test_compose_title_builders_emit_short_mode_badges` to cover all five pure builders across line, file, range, and PR anchors. Existing specs across `compose_spec`, `local_review_spec`, `popup_spec`, `conversation_view_spec`, and `panel_view_spec` update their floating-window lookups and assert exact border titles (`editor.open` pads every border title with one space on each side, such as `" [github] README.md:2 "`, `" [local] Reply "`, `" [github] Edit "`, and `" [github] Promote · PR Conversation "`), preventing stray suffixes from passing substring checks.

Interface change:

Every compose float<sup>G2</sup> top border displays the shortened `[github]` or `[local]` prefix. Live terminal screenshots are blocked because no GUI terminal capture host is available in a headless session, so the wireframe below shows the four compose float border styles.

```text
1. New comment on a diff line (and after pressing <C-g> to flip destination)
╭──────────────────────────── [github] README.md:2 ─────────────────────────────╮
│ ...                                                                           │
╰─ <C-s> save · <C-g> flip dest · <M-s> other dest · <C-g>s suggest · q cancel ─╯

╭───────────────────────────── [local] README.md:2 ─────────────────────────────╮
│ ...                                                                           │
╰─ <C-s> save · <C-g> flip dest · <M-s> other dest · <C-g>s suggest · q cancel ─╯

2. Standalone PR comment (gp, or c in PR conversation view)
╭────────────────────────── [github] PR Conversation ───────────────────────────╮

3. Reply (r) and Edit (e) from thread popup or PR conversation view
╭─────────────────────────────── [github] Reply ────────────────────────────────╮
╭──────────────────────────────── [local] Reply ────────────────────────────────╮
╭──────────────────────────────── [github] Edit ────────────────────────────────╮
╭───────────────────────────────── [local] Edit ────────────────────────────────╮

4. Promote local thread to GitHub (p)
╭─────────────────────── [github] Promote · README.md:2 ────────────────────────╮
╭────────────────────── [github] Promote · PR Conversation ─────────────────────╮
```

Decisions:

- **Apply `[github]` and `[local]` uniformly across new comments, replies, edits, and local-thread promotions instead of shortening only new-comment titles.** Leaving `[Local reply] Reply`, `[Edit GitHub comment]`, and `[Promote → GitHub]` unchanged was rejected because mixed capitalization, duplicated words, and arrow punctuation would remain across sibling compose windows.
- **Format every GitHub reply as `[github] Reply` regardless of `session.view.draftCount` instead of switching to `[github draft] Reply` when drafts exist.** Keeping a draft qualifier in the compose title was rejected because new GitHub line comments also create drafts yet display `[github]`, while pending draft counts already appear in the statusline and `:AvaReview submit`.
- **Reuse `render_threads.is_local_thread` in `lua/ava-review/comments/compose/init.lua` instead of keeping inline `origin` and `kind` checks.** Inline checks were rejected because every other Lua view (`popup`, `conversation`, `views/threads`) already shares `is_local_thread` as the single predicate for local threads<sup>G4</sup>.

Not handled:

- Displaying the active comment mode (`[github]` or `[local]`) in the statusline or diff sidebar header and adding a standalone mode-toggle shortcut are out of scope for this branch and tracked separately (`JPR-5`).
- Badges outside the compose float<sup>G2</sup> (such as `[local · unsent]` in thread popups<sup>G9</sup> and `[local]` on unpushed files in the PR sidebar panel<sup>G8</sup>) already use concise lowercase styling and remain unchanged.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Build the release engine binary before starting a review session:

   ```sh
   cargo build --release -p ava-review
   ```

2. Launch Neovim in a checkout of this branch with the plugin on `runtimepath`:

   ```sh
   nvim --clean --cmd "set rtp+=."
   ```

3. Start an unlinked local session<sup>G10</sup> to verify locked-local compose titles without needing GitHub credentials:

   > :AvaReview local

4. Open a changed file from the PR sidebar panel<sup>G8</sup> or diff stream<sup>G3</sup>, place the cursor on a diff line, and press `gc`.
   - **Before this change:** the compose float<sup>G2</sup> border showed `[Local → agent] <path>:<line>`.
   - **Now:** the compose float<sup>G2</sup> border shows `[local] <path>:<line>`. Close with `q`.

5. Open a real pull request review session (`:AvaReview open`) to verify GitHub and toggleable compose titles:
   - Press `gc` on a diff line: confirm the border reads `[github] <path>:<line>`.
   - Press `<C-g>` in Normal or Insert mode: confirm the border toggles between `[github] <path>:<line>` and `[local] <path>:<line>`.
   - Press `gp`: confirm the border reads `[github] PR Conversation` (previously `[GitHub comment] PR Conversation`).
   - Open a thread popup<sup>G9</sup> (`gt`) or `:AvaReview conversation`, then press `r` (reply), `e` (edit own comment), and `p` (promote local thread<sup>G4</sup>): confirm the borders read `[github] Reply` / `[local] Reply`, `[github] Edit` / `[local] Edit`, and `[github] Promote · <location>`.

6. Run the targeted compose, popup, conversation, panel, and local-review Lua specs in headless Neovim, confirming each prints `...: ok`:

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/compose_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/local_review_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/popup_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/panel_view_spec.lua
   ```

7. Run the full workspace verification suite (formatting, clippy, Rust tests, and all Lua specs):

   ```sh
   just check
   ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Comment anchor (anchor) | The code or pull request location a comment attaches to: a single diff line, a multi-line range, a whole file, or the top-level PR conversation. |
| **G2** Compose float | The centered rounded floating Markdown buffer where a reviewer writes a new comment, reply, edit, or promotion before submitting with `<C-s>`. |
| **G3** Diff stream | The read-only Neovim buffer (`ava-review://stream/<n>`) showing every changed file in a review as one continuous diff where the reviewer can press `<CR>` to open a file. |
| **G4** Local thread | A review note stored only in the local session state (for sending to the coding agent) rather than posted to GitHub unless explicitly promoted. |
| **G5** Local-only worktree file | A file created or modified in the local worktree that has not been pushed to the remote pull request branch yet; `ava-review.nvim` locks comments on it to `[local]` until pushed. |
| **G6** Pending review | GitHub's batched draft pull request review where new inline comments accumulate until published together through `:AvaReview submit`. |
| **G7** PR conversation view | The read-only Neovim buffer (`ava-review://conversation/<n>`) listing top-level pull request comments and nested replies as cards, with bare single-key actions to comment, reply, edit, or promote. |
| **G8** PR sidebar panel | The collapsible file-tree sidebar shown beside the main review window, listing changed files, viewed progress, thread counts, and a link to the PR conversation view<sup>G7</sup>. |
| **G9** Thread popup | The floating thread inspector opened with `gt` on a diff line, where bare single keys trigger `r` reply, `e` edit, `p` promote, `R` resolve, and `+` react. |
| **G10** Unlinked local session | A review session opened with `:AvaReview local` when the current branch has no linked GitHub pull request, locking every compose float<sup>G2</sup> to `[local]` with `<C-g>` disabled. |

</small>
