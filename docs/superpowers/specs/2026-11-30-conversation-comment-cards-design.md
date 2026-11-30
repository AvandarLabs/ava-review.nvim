# Conversation Comment Cards Design

**Date:** 2026-11-30
**Branch:** `feat/conversation-comment-cards`
**Size:** Medium change (Lua only, no engine or protocol change)

## Intent and Why

The unified Diff summary + Conversation buffer (`jpr://conversation/<key>`,
`filetype=markdown`) is drawn by the reviewer's Markdown renderer
(render-markdown.nvim in practice). Each PR conversation comment should read as
its own card in a thread, replies should read as indented cards under their
root comment, and the Markdown inside every comment (tables, links, bold, code)
must render as Markdown.

## Root Cause of the Current Bug

`lua/jpr/render/comment_text.lua` `build_box_lines` draws each message as an
ASCII box made of buffer text: `|` on both sides of every row, `____` top and
bottom rules, and each row hard-wrapped to the box width. Because the buffer is
Markdown:

- every `|...|` row parses as a table row, which also corrupts real tables in
  the comment body;
- a `____` rule parses as a thematic break;
- hard wrapping splits long lines, links, and table rows mid-token.

The callers are `lua/jpr/render/threads/popup_layout.lua`
(`append_boxed_message`, used when `opts.box`) and
`lua/jpr/views/conversation/layout.lua` (`append_thread` passes `box = true`,
replies `indent = 4`). No other caller exists (thread popups use the plain
layout).

## Decisions Already Made

- **A1: Extmark cards.** Buffer text stays pure Markdown. All card chrome is
  extmarks (and, per this design, the window gutter), invisible to the parser.
- **A2: Reply cards.** Replies are indented cards with a `↳` marker and a
  different rail color.

## Goals

- Comment bodies reach the buffer as unmodified Markdown lines (no rails,
  rules, or hard wraps), so tables, links, emphasis, and code render.
- Each message is a card: a top edge on its header line, a left rail on every
  screen row (including soft-wrapped rows), a card background, and a bottom
  edge. Replies are visibly indented and use a different rail color.
- Sync tags, `syncError`, the recoverable-body note, reactions, and local
  thread tags (highlighted `JprThreadLocal`) stay visible.
- `message_ranges` keep mapping every card line, header included, to its
  message so `r`, `e`, `d`, `p`, `s`, `+`, `X` and mouse selection keep working.
- Markdown blocks never merge across cards.
- Window options the cards need never leak into diffs or files later shown in
  the shared main window.

## Non-Goals

- Changing thread popups, stream thread previews, or `:Jpr expand` lines.
- Stripping link reference definitions such as Vercel's `[vc]: #...` (follow-up).
- Reformatting timestamps, collapsing long threads, or adding commands. No
  `:Jpr` command or option changes, so the Command Palette schemas are untouched.

## Constraints

- Layout building stays pure and testable: lines, highlights, extmark specs,
  per-line card parts, and message ranges. Painting stays separate.
- Functions stay at or under 45 lines and follow the naming rules in
  `CLAUDE.md` (`create*`, `build*`, `*_to_*`, `*_from_*`).
- Red/green TDD with headless Lua specs (`./scripts/test-lua.sh`); `just check`
  green after every task.
- No em dashes in code, comments, docs, or user-facing text.

## Spike Findings

The first spike (Neovim 0.12.6, the reviewer's config, render-markdown) drew
the rail as inline `virt_text` (`│ `) at column 0 of every card line with a
`line_hl_group` card background, the header as a real buffer line decorated
with an inline `╭─ ` plus an end-of-line rule, and the bottom edge as
`virt_lines`. Tables, links, bold, and soft wrap rendered correctly. Two
lessons carry over unchanged:

- The header must be a real buffer line (a `virt_lines` header duplicated and
  could not hold the cursor).
- No `[...]` in buffer text: render-markdown conceals the brackets of any
  shortcut reference link (`[local]` shows as `local`, `vercel[bot]` as
  `vercelbot`).

Its known flaw: soft-wrapped rows of an indented reply show `showbreak` at
column 0, not at the reply's indent, because `breakindent` ignores inline
virtual text and `showbreak` is one value per window.

A second spike kept everything else but moved the left rail into a
window-local `statuscolumn`. Captured in tmux at 72 columns with the reviewer's
config and render-markdown:

```text
     Conversation (2 comments)

╭─── @vercel (bot) · 2026-11-30 20:17 (edited) ─────────────────────────
│    concurrent edit on GitHub won; press e to recover your offline text
│
│    The latest updates on your projects. Learn more about 󰖟 Vercel
│    for GitHub.
│    ╭─────────┬────────────┬───────────┬─────────────────────────╮
│    │ Project │ Deployment │ Actions   │ Updated                 │
│    ├━────────┼━───────────┼━──────────┼━────────────────────────┤
│    │ avandar │ Ready      │ 󰖟 Preview │ Nov 30, 2026 8:21pm UTC │
│    ╰─────────┴────────────┴───────────┴─────────────────────────╯
│    👍 2*  👀 1
╰───────────────────────────────────────────────────────────────────────
  ╭─ ↳ @pablo · 2026-11-30 20:30 · local · unsent ──────────────────────
  │
  │  Looks good, merging after CI. A very long line that should
  │  soft wrap within the window because it keeps going and going past
  │  the edge.
  │
  ╰─────────────────────────────────────────────────────────────────────
```

Every wrapped row keeps its rail at the card's own indent, the table borders
sit inside the card, and nothing in the text area shifts render-markdown's
columns. Headless checks also confirmed: the `statuscolumn` is drawn with
`number`, `relativenumber`, and `signcolumn` off; `v:virtnum` is positive on
wrapped rows and negative on virtual lines; `nvim_eval_statusline` with
`use_statuscol_lnum` sets `g:statusline_winid`; `line_hl_group` does not reach
the `statuscolumn`; a background-only `CursorLine` is drawn beneath a
`line_hl_group`; and the `statuscolumn` only redraws on cursor movement while
`cursorline` is set.

## Approaches Considered for the Left Rail

1. **Inline virtual text rail plus `showbreak` (first spike):** rejected. One
   window-wide `showbreak` cannot put the continuation rail at both the root
   indent and the reply indent, and `breakindent` does not count inline
   virtual text.
2. **Real indentation in buffer text:** rejected. Indenting Markdown changes
   its meaning (four spaces is a code block, nested lists shift) and breaks A1.
3. **Window-local `statuscolumn` rail (chosen):** the gutter is evaluated per
   screen row with `v:lnum` and `v:virtnum`, so wrapped rows and virtual lines
   inside a card get the rail at the card's indent. The text area holds no
   inline virtual text on Markdown lines, so render-markdown's tables and code
   blocks align exactly. Trade-off: the gutter has one width per window, so
   root and reply text start at the same column; the reply card (rail,
   background, edges) is the part that is indented.
4. **A floating window per card:** rejected. Scrolling, cursor movement, and
   message actions across dozens of floats are fragile and slow.

## Design Details

### 1. Buffer text model

Each message becomes these buffer lines, in order. Only the header and the
body carry text; every other line is blank in the buffer, so Markdown always
sees a blank line between cards.

| Line | Buffer text | Card part | Chrome |
| --- | --- | --- | --- |
| Header | `@login · created (edited) · tags` (reply: `↳ ` prefix) | `top` | card background, header highlights, end-of-line rule |
| Note (0 to 2) | blank | `inner` | card background, inline note text |
| Spacer (only when the body is not empty) | blank | `inner` | card background |
| Body (0 or more) | the rendered Markdown body, one line per line | `inner` | card background |
| Trailing blank | blank | `inner` | card background (render-markdown draws a closing table border here) |
| Reactions (0 or 1) | blank | `inner` | card background, inline reaction text |
| Bottom edge | blank | `bottom` | overlay rule, no background |

- After a thread's last card, one plain blank line separates it from the next
  thread. Root and replies of the same thread need no extra blank: the bottom
  edge line already is one.
- The body is `comment_text.render_body(message.body)` split on newlines with
  no indentation and no wrapping.
- **Unclosed fences:** a blank line does not end a fenced code block, so a body
  whose last fence never closes would swallow every later card.
  `comment_text.close_unterminated_fence(lines)` appends a matching closing
  fence (CommonMark rules: up to three spaces of indent, three or more
  backticks or tildes, a backtick fence's info string has no backtick, the
  closer uses the same character and is at least as long). GitHub renders each
  comment on its own, so this matches what the author saw. The PR description
  at the top of the same buffer goes through the same function for the same
  reason.

### 2. Header line

`card_header.create_card_header(message, opts)` returns `{ text, spans }`:

- `↳ ` (reply only, `JprCommentReplyRail`), then `@login` (`JprAuthor`), then
  ` · created` plus ` (edited)` when `updated ~= created` (`JprMuted`).
- A sync tag after ` · `: `draft`, `queued`, `sending` (`JprThreadDraft`) or
  `failed` (`JprThreadFailed`). Published messages have none.
- On a local thread's root card, its tags after ` · `: `local`,
  `local · unsent`, `local · sent #N`, or `local · answered`, then `promoted`
  (each `JprThreadLocal`). `threads.create_local_tags_from_thread(thread)`
  produces them, and `build_local_badge_from_thread` is rebuilt on top of it
  so popups, stream previews, and the panel keep their exact `[...]` badges.
- A bot login `name[bot]` shows as `name (bot)`, since Markdown would conceal
  the brackets. Logins go through `one_line`.
- **Badges are safe buffer text, not virtual text.** End-of-line virtual text
  is clipped at the window edge and never wraps, so a `failed` tag could
  disappear in a narrow window; header text wraps and stays searchable. The
  text contains no `[`, no leading `#`, and no line-start list markers, so it
  always parses as a plain paragraph.

### 3. Notes and reactions

Notes and reactions are not Markdown, so they never enter buffer text. Each one
is inline virtual text on its own blank card line, which wraps with `wrap` and
keeps the rail on wrapped rows:

- `syncError`: `error: <one_line(syncError)>` in `JprError`.
- `recoverableBody`: `concurrent edit on GitHub won; press e to recover your
  offline text` in `JprThreadDraft` (the brackets of the old wording are gone).
- Reactions: `threads.build_reactions_line(reactions)` (`👍 2*  👀 1`) in
  `JprReactionActive`, placed after the trailing blank so it never sits where
  render-markdown draws a table's bottom border.

### 4. Card chrome as extmark specs

The pure layout records chrome in two new layout fields that
`create_message_layout` initializes for every layout:

- `layout.extmarks`: `{ line (0-based), col, opts }` specs for
  `nvim_buf_set_extmark`:
  - `line_hl_group` (`JprCommentCard` or `JprCommentReplyCard`, priority 10)
    on every `top` and `inner` line;
  - on the header, an `eol` rule (`─` repeated `rule_width` times) in the
    gutter group, so it draws the rail color on the card background after
    Neovim's one-cell end-of-line gap;
  - on the bottom edge, an `overlay` rule in the rail group, starting at text
    column 0 so it continues the gutter's `╰────`;
  - inline note and reaction virtual text.
- `layout.card_lines`: `{ [line_number] = { part, is_reply } }` for every card
  line, read by the gutter.

`rule_width` is `vim.o.columns`, the widest a window can be; Neovim clips both
rules at the window edge, so they always reach it without a resize hook.

### 5. The gutter (`statuscolumn`)

`card_gutter.build_gutter_text(card_line, { virtnum, is_cursor_line })` is pure
and returns a `statuscolumn` format string exactly `GUTTER_WIDTH = 5` cells
wide. Reply cards sit `REPLY_INDENT = 2` cells right of root cards.

| Row | Root card | Reply card |
| --- | --- | --- |
| Header (`virtnum == 0`) | `╭─── ` | `  ╭─ ` |
| Header wrapped, inner, virtual lines inside the card | `│    ` | `  │  ` |
| Bottom edge (`virtnum == 0`) | `╰────` | `  ╰──` |
| Outside a card, or a bottom edge's wrapped or virtual rows | five blanks | five blanks |

- Rails and corners use the derived gutter group (rail foreground on card
  background) so the card background starts at the rail; bottom edges use the
  plain rail group; reply indentation and blank gutters use `Normal`.
- **Cursor marker:** a background-only `CursorLine` is drawn beneath the card
  background, so inside a card the current line would be invisible. When the
  window has `cursorline` set, the gutter draws the cursor line's rail heavy
  (`┃`, and `┎` on a header row). The `statuscolumn` is redrawn on cursor
  movement only while `cursorline` is set, so the marker follows the same
  switch the reviewer already uses.
- `lua/jpr/views/conversation/gutter.lua` owns the runtime side: a registry
  from buffer to `card_lines` (`attach` on every paint, `detach` on
  `BufWipeout`), and `render()`, the `statuscolumn` entry point, which reads
  `g:statusline_winid`, `v:lnum`, and `v:virtnum` and returns a blank gutter
  when the window is gone.

### 6. Window options

`gutter.apply_window_options(win)` runs in `conversation.show` after the buffer
is placed in the main window and sets, with `scope = "local"`: `wrap`,
`linebreak`, `breakindent`, `showbreak=NONE` (so a global `showbreak` adds no
mark after the rail), `number`, `relativenumber` and `signcolumn=no`,
`foldcolumn=0` (so the gutter is exactly five cells), the `statuscolumn`
expression, and `scrollbind`/`cursorbind` off.

`scope = "local"` is `:setlocal`, which Neovim stores per buffer in a window:
when another buffer enters the window it gets its own saved options, or the
window's global values for a buffer never shown there, and the conversation's
options come back when the conversation returns. A headless experiment
confirmed this for `statuscolumn`, `showbreak`, and `breakindent` with both
`nvim_win_set_buf` and `:edit`, so no `BufWinLeave` restore is needed. Specs pin
it: a file opened in the main window after the conversation keeps an empty
`statuscolumn`, its own `number` and `signcolumn`, and no `linebreak`.

### 7. Highlight groups

Defined in `lua/jpr/highlights/init.lua`:

| Group | Default | Purpose |
| --- | --- | --- |
| `JprCommentCard` | link `NormalFloat` | root card background |
| `JprCommentReplyCard` | link `JprCommentCard` | reply card background (same by default, overridable) |
| `JprCommentRail` | link `DiagnosticInfo` | root rail, edges, and rules |
| `JprCommentReplyRail` | link `DiagnosticOk` | reply rail, edges, rules, and the `↳` marker |
| `JprCommentGutter` | derived | `JprCommentRail` foreground on `JprCommentCard` background |
| `JprCommentReplyGutter` | derived | `JprCommentReplyRail` foreground on `JprCommentReplyCard` background |

A `statuscolumn` item takes exactly one highlight group and cannot stack two,
so the gutter groups are derived (`create_card_gutter_highlight`, foreground
and `ctermfg` from the rail, background and `ctermbg` from the card) and
recomputed by `define_highlights`, which already runs on every `ColorScheme`.
Users override the four source groups. When a colorscheme gives `NormalFloat`
no background, cards keep their rails and edges without a fill.

### 8. Message ranges and actions

Each card's range runs from its header through its bottom edge, recorded by a
shared `popup_layout.add_message_range(layout, thread, message, first_line)`
that the plain popup path uses too. The blank line between threads belongs to
no range, so `find_message_at_line` resolves it to the preceding message, as
the blank after each boxed message did before. `jpr.views.conversation.actions`
does not change.

### 9. Modules

| File | Status | Responsibility |
| --- | --- | --- |
| `lua/jpr/render/comment_text.lua` | modified | adds `close_unterminated_fence`; loses `build_box_lines` and its helpers |
| `lua/jpr/render/threads/card_header.lua` | new | pure header text and highlight spans |
| `lua/jpr/render/threads/card_gutter.lua` | new | pure gutter text, widths, and card group names |
| `lua/jpr/render/threads/card_layout.lua` | new | pure card lines, card parts, extmark specs, and range |
| `lua/jpr/render/threads/popup_layout.lua` | modified | layout gains `extmarks` and `card_lines`; shared `add_message_range`; boxed path removed |
| `lua/jpr/render/threads/init.lua` | modified | `create_local_tags_from_thread`, `append_card_message`; `append_formatted_message` loses `opts` |
| `lua/jpr/views/conversation/gutter.lua` | new | gutter registry, `statuscolumn` entry, window options |
| `lua/jpr/views/conversation/layout.lua` | modified | threads as cards, PR body fence closing, paints extmarks and attaches the gutter |
| `lua/jpr/views/conversation/init.lua` | modified | applies window options, detaches on wipe, passes `vim.o.columns` |
| `lua/jpr/highlights/init.lua` | modified | card groups and derived gutter groups |

### 10. Removing the ASCII box

`build_box_lines`, `pad_display`, `append_segment_rows`, the `wrap_text`
import, `message_segments`, `append_boxed_message`, and the `box`, `width`,
`indent`, and `local_badge` options go away. A grep confirms the conversation
layout and `tests/lua/comment_text_spec.lua` are the only users.

## Testing

- `tests/lua/comment_text_spec.lua`: fence closing (open, closed, longer
  opener, backtick info string, indented code, no mutation).
- `tests/lua/threads_render_spec.lua`: `create_local_tags_from_thread`; the
  existing badge assertions guard the rebuilt `build_local_badge_from_thread`.
- `tests/lua/highlights_spec.lua`: links and derived gutter groups.
- `tests/lua/comment_cards_spec.lua` (new, pure): headers, gutter strings,
  card lines and parts, extmark specs, ranges, empty bodies, unclosed fences,
  bot logins, and no `[` in buffer text.
- `tests/lua/conversation_gutter_spec.lua` (new, headless window):
  `nvim_eval_statusline` per line, cursor marker, detach, option locality, and
  a screen read (`screenstring`) of a painted conversation in a 40-column
  window asserting that a wrapped reply row starts with `  │  `, the reply
  header with `  ╭─ ↳ @bob`, and both bottom edges reach the window edge.
- `tests/lua/conversation_view_spec/`: box assertions replaced by card
  assertions, badges and notes read from header text and virtual text, and a
  main-window round trip proving options stay local.

## Documentation

`docs/architecture.md` (the `jpr.render.comment_text`, `jpr.render.threads`,
`jpr.views.conversation`, and `jpr.highlights` rows, plus the spec list),
`docs/decisions.md` (a new decision entry), and `README.md` (the highlight
groups paragraph) are updated in the same branch.

## Risks and Mitigations

- **Another plugin sets `statuscolumn` on `BufWinEnter`.** The conversation sets
  its options after `nvim_win_set_buf`, so it wins for its own buffer.
- **`NormalFloat` equals `Normal` in some colorschemes.** Cards still have rails
  and edges; users can override `JprCommentCard`.
- **A raw HTML block of types 1 to 5 (`<script`, `<style`, `<pre` left open)
  ignores blank lines.** `render_body` converts paired tags and drops comments,
  so this needs a malformed body; noted, not handled.
- **Footer hints still use `[c]omment` brackets** that render-markdown
  conceals. Pre-existing and outside cards; listed as a follow-up.

## Follow-ups (out of scope)

- Strip link reference definitions such as Vercel's `[vc]: #...` from rendered
  bodies.
- Replace the footer's `[x]` hint brackets in Markdown buffers.
