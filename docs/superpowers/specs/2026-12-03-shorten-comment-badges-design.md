# Shorten Comment Box Mode Badges (`[github]` and `[local]`) Design

## Intent and Why

The comment compose float currently displays verbose, inconsistent titles across its four entrypoints:

- New comments: `[GitHub draft] <location>`, `[GitHub comment] PR Conversation`, and `[Local → agent] <location>`.
- Replies: `[GitHub reply] Reply`, `[GitHub draft] Reply`, and `[Local reply] Reply`.
- Edits: `[Edit GitHub comment]` and `[Edit local comment]`.
- Promotions: `[Promote → GitHub] <location>`.

These labels repeat context (`[Local reply] Reply` says "reply" twice), mix capitalization (`GitHub`/`Local` vs the lowercase `[local]` badges already used in the sidebar, thread popup, conversation cards, and command palette), and consume horizontal border width in floating windows.

`JPR-7` standardizes all comment compose box titles onto concise lowercase `[github]` and `[local]` destination badges, establishing a single consistent grammar before `JPR-5` surfaces the same active comment mode badge in the statusline and review header.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Replace the verbose compose destination badges with concise `[github]` and `[local]` badges across all compose floats.
  - Centralize pure compose badge and title builders in `lua/ava-review/comments/compose/editor.lua` so new comments, destination flips (`<C-g>`), replies, edits, and promotions share one source of truth.
  - Check and unify every compose title builder (`open_new`, `flip_destination`, `open_reply`, `open_edit`, `open_promote`) for consistency and brevity.
  - Update all Lua specs asserting old badge strings, add direct unit tests for the pure badge/title builders and unlinked local compose titles, update active docs (`README.md`, `docs/architecture.md`), and keep `just check` green.
- **Non-Goals:**
  - Adding a statusline or panel header comment-mode indicator, or a standalone mode-toggle shortcut (scoped to `JPR-5`).
  - Changing compose footer hints, keybindings (`<C-s>`, `<C-g>`, `<M-s>`, `<C-g>s`, `q`, `<Esc>`), JSON-RPC methods or payloads, or any Rust crate.
  - Changing badges outside the compose float (such as `[local · unsent]`, `[local]`, and `[promoted]` in the sidebar, thread popup, or conversation cards), which already use concise lowercase formatting.
  - Rewriting historical specs, plans, or archived walkthroughs under `docs/superpowers/` and `docs/code-walkthroughs/`.
- **Anti-Goals:**
  - Leaving legacy `[GitHub draft]`, `[GitHub comment]`, `[Local → agent]`, `[Local reply]`, `[GitHub reply]`, `[Edit local comment]`, `[Edit GitHub comment]`, or `[Promote → GitHub]` titles in any compose entrypoint.
  - Reintroducing draft-vs-published distinctions (`[github draft]`) inside compose window titles; draft count is already communicated in the statusline, thread markers, and `:AvaReview submit`.

## Approaches Considered

1. **Unified pure badge and title builders in `editor.lua` using `[<mode>] <context>` across all four compose entrypoints (Chosen):**
   - `editor.build_badge_from_origin(origin)` maps `"local"` to `"[local]"` and everything else (`"github"`, `nil`) to `"[github]"`.
   - Every compose window opens with a predictable, compact `[github]` or `[local]` prefix:
     - New comment / `<C-g>` flip: `[github] <location>` / `[local] <location>`
     - Reply: `[github] Reply` / `[local] Reply`
     - Edit: `[github] Edit` / `[local] Edit`
     - Promote: `[github] Promote · <location>`
   - Removes inline badge duplication and the `draftCount > 0` reply-badge special case from `lua/ava-review/comments/compose/init.lua`.
   - Uses `ava-review.nvim`'s established ` · ` separator in `Promote · <location>` and keeps `Promote` searchable in tests and clear to reviewers.
2. **Shorten only `editor.build_title_from_anchor` (`open_new` and `flip_destination`), leaving `open_reply`, `open_edit`, and `open_promote` untouched:**
   - Rejected because `JPR-7`'s acceptance criteria explicitly call for checking reply and edit title builders for consistency and brevity. Keeping `[Local reply] Reply` and `[Edit GitHub comment]` alongside `[local]` / `[github]` leaves inconsistent casing and duplicated words.
3. **Preserve `[github draft]` for code comments and pending-review replies while shortening local to `[local]`:**
   - Rejected because `JPR-7` explicitly requires `[github]` for GitHub comments and drafts alike; keeping `"draft"` defeats the brevity and uniformity goal.

## Component Design

### 1. Pure Badge and Title Builders (`lua/ava-review/comments/compose/editor.lua`)

Keep `M.build_location_from_anchor(anchor)` unchanged and add/update the pure title builders directly alongside it:

- `M.build_badge_from_origin(origin)`: returns `"[local]"` when `origin == "local"`, otherwise `"[github]"`.
- `M.build_title_from_anchor(anchor, origin)`: returns `M.build_badge_from_origin(origin) .. " " .. M.build_location_from_anchor(anchor)`.
  - Code line: `[github] README.md:2` / `[local] README.md:2`
  - Code range: `[github] README.md:1-3` / `[local] README.md:1-3`
  - File anchor: `[github] README.md` / `[local] README.md`
  - PR conversation: `[github] PR Conversation` / `[local] PR Conversation`
- `M.build_reply_title_from_origin(origin)`: returns `M.build_badge_from_origin(origin) .. " Reply"` (`[github] Reply` / `[local] Reply`).
- `M.build_edit_title_from_origin(origin)`: returns `M.build_badge_from_origin(origin) .. " Edit"` (`[github] Edit` / `[local] Edit`).
- `M.build_promote_title_from_anchor(anchor)`: returns `M.build_badge_from_origin("github") .. " Promote · " .. M.build_location_from_anchor(anchor)` (`[github] Promote · README.md:2`, `[github] Promote · PR Conversation`).

`flip_destination(session, compose)` already invokes `M.build_title_from_anchor(compose.anchor, compose.origin)`, so pressing `<C-g>` in Normal or Insert mode updates the window title directly between `[github] <location>` and `[local] <location>` with no extra logic needed.

### 2. Compose Entrypoints (`lua/ava-review/comments/compose/init.lua`)

- Add a small local helper `is_local_thread(thread)`: returns `type(thread) == "table" and (thread.origin == "local" or thread.kind == "local")`.
- `M.open_new`: already calls `editor.build_title_from_anchor(anchor, origin)` (no signature or call-site change required).
- `M.open_reply(session, thread)`: resolve `local origin = is_local_thread(thread) and "local" or "github"` and pass `title = editor.build_reply_title_from_origin(origin)` to `editor.open`. Remove the unused `session.view.draftCount > 0` badge override; reply submission and docked `reply_history` behavior stay unchanged.
- `M.open_edit(session, message, thread)`: resolve `local is_local = is_local_thread(thread) or message.sync == nil or message.sync == vim.NIL`, `local origin = is_local and "local" or "github"`, and pass `title = editor.build_edit_title_from_origin(origin)` to `editor.open`.
- `M.open_promote(session, thread)`: pass `title = editor.build_promote_title_from_anchor(thread.anchor)` to `editor.open`.

### 3. Test Coverage

- `tests/lua/compose_spec.lua`: update `find_compose_win` helper from `helpers.find_floating_win("GitHub")` to `helpers.find_floating_win("[github]")`.
- `tests/lua/compose_spec/basic_and_suggestions.lua`:
  - Add pure unit assertions covering `build_badge_from_origin`, `build_title_from_anchor` (line, range, file, PR conversation, github/local/nil), `build_reply_title_from_origin`, `build_edit_title_from_origin`, and `build_promote_title_from_anchor`.
  - Update floating window title assertions to `[github] README.md:2` and `[github] PR Conversation`.
- `tests/lua/compose_spec/reply_edit_and_origins.lua`:
  - Update `open_reply` assertions (`draftCount = 0` and `draftCount = 2` both render `[github] Reply`; local thread renders `[local] Reply`).
  - Update `open_edit` assertions (`[github] Edit`, `[local] Edit` for missing and `vim.NIL` sync).
  - Update destination flip (`<C-g>` in Normal and Insert mode), sticky destination, file/range local comments, and local-only file lock assertions to `[github] <location>` and `[local] <location>`.
  - Update `open_promote` assertions to `[github] Promote · README.md:2` and `[github] Promote · PR Conversation`.
- `tests/lua/local_review_spec.lua`: assert unlinked local session compose window title contains `[local] src/a.rs:1`.
- `tests/lua/popup_spec.lua`, `tests/lua/popup_spec/multi_thread.lua`, `tests/lua/conversation_view_spec/render_and_compose.lua`, `tests/lua/conversation_view_spec/actions.lua`, and `tests/lua/panel_view_spec/comments_and_filter.lua`: update floating window title queries and assertions to `[github]`, `[local]`, `[github] Reply`, `[local] Reply`, `[github] Edit`, and `[github] Promote · PR Conversation`.

### 4. Documentation Alignment

- `README.md`: note the `[github]` / `[local]` compose box badges in the Compose float summary under "Inside the comment and review windows".
- `docs/architecture.md`: note `[github]` / `[local]` compose title badges and pure title builders in the `ava-review.comments.compose` module table row.
