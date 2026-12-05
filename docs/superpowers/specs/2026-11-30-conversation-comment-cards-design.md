# Conversation Comment Cards Design

**Date:** 2026-11-30
**Branch:** `feat/conversation-comment-cards`
**Size:** Medium change (Lua only, no engine or protocol change)

> **Superseded in part (2026-12-02, branch `fix/reply-cards-and-header-color`).**
> Replies no longer indent their text: reply text starts at the root text
> column and a reply card nests only through its rail, corners, and bottom
> edge drawn two cells right in the gutter (the choice to nest replies by
> their rail rather than their text). The reply indent chunks, reply reflow,
> reply table separation, text width measuring, and the `WinResized` relayout
> described in Spike 3 and Design Details 3 to 7 are gone; the view now
> redraws only when `columns` grows past the rule width.
> Card lines are painted with derived background-only groups
> (`AvaReviewCommentCardLine`, `AvaReviewCommentReplyCardLine`) instead of
> `AvaReviewCommentCard` and `AvaReviewCommentReplyCard`, whose `NormalFloat` foreground
> flattened the header colors. See `docs/decisions.md` ("Reply cards nest by
> their rail, and card lines are painted background-only") for the current
> design.

## Intent and Why

The unified Diff summary + Conversation buffer (`ava-review://conversation/<key>`,
`filetype=markdown`) is drawn by the reviewer's Markdown renderer
(render-markdown.nvim in practice). Each PR conversation comment should read as
its own card in a thread, replies should read as indented cards (text included)
under their root comment, and the Markdown inside every comment (tables, links,
bold, code) must render as Markdown.

## Root Cause of the Current Bug

`lua/ava-review/render/comment_text.lua` `build_box_lines` draws each message as an
ASCII box made of buffer text: `|` on both sides of every row, `____` top and
bottom rules, and each row hard-wrapped to the box width. Because the buffer is
Markdown:

- every `|...|` row parses as a table row, which also corrupts real tables in
  the comment body;
- a `____` rule parses as a thematic break;
- hard wrapping splits long lines, links, and table rows mid-token.

The callers are `lua/ava-review/render/threads/popup_layout.lua`
(`append_boxed_message`, used when `opts.box`) and
`lua/ava-review/views/conversation/layout.lua` (`append_thread` passes `box = true`,
replies `indent = 4`). No other caller exists (thread popups use the plain
layout).

## Decisions Already Made

- **A1: Extmark cards.** Buffer text stays pure Markdown. All card chrome is
  extmarks (and, per this design, the window gutter), invisible to the parser.
- **A2: Reply cards.** Replies are indented cards with a `↳` marker and a
  different rail color.
- **C1: Reply text is indented too**, not only the reply card's rail,
  background, and edges, and never with leading spaces in buffer text (four
  spaces would turn a paragraph into a code block).

## Goals

- Comment bodies reach the buffer as Markdown with the same meaning as the
  original (no rails, rules, leading spaces, or character-level hard wraps), so
  tables, links, emphasis, and code render.
- Each message is a card: a top edge on its header line, a left rail on every
  screen row (including soft-wrapped rows), a card background, and a bottom
  edge. A reply card, text included, is the root card shifted right by two
  cells, with a different rail color.
- Sync tags, `syncError`, the recoverable-body note, reactions, and local
  thread tags (highlighted `AvaReviewThreadLocal`) stay visible.
- `message_ranges` keep mapping every card line, header included, to its
  message so `r`, `e`, `d`, `p`, `s`, `+`, `X` and mouse selection keep working.
- Markdown blocks never merge across cards.
- Window options the cards need never leak into diffs or files later shown in
  the shared main window.

## Non-Goals

- Changing thread popups, stream thread previews, or `:AvaReview expand` lines.
- Reflowing root comments (they soft-wrap cleanly) or the PR description.
- Stripping link reference definitions such as Vercel's `[vc]: #...` (follow-up).
- Reformatting timestamps, collapsing long threads, or adding commands. No
  `:AvaReview` command or option changes, so the Command Palette schemas are untouched.

## Constraints

- Layout building stays pure and testable: lines, highlights, extmark specs,
  per-line card parts, and message ranges. Painting stays separate.
- Functions stay at or under 45 lines and follow the naming rules in
  `CLAUDE.md` (`create*`, `build*`, `*_to_*`, `*_from_*`).
- Red/green TDD with headless Lua specs (`./scripts/test-lua.sh`); `just check`
  green after every task.
- No em dashes in code, comments, docs, or user-facing text.

## Spike Findings

All spikes ran on Neovim 0.12.6 with the reviewer's config and render-markdown,
captured through tmux, plus headless `screenstring` checks.

**Spike 1 (inline rail).** The rail was inline `virt_text` (`│ `) at column 0
of every card line with a `line_hl_group` card background; the header was a
real buffer line with an inline `╭─ ` and an end-of-line rule; the bottom edge
was `virt_lines`. Tables, links, bold, and soft wrap rendered. Two lessons carry
over: the header must be a real buffer line (a `virt_lines` header duplicated
and could not hold the cursor), and no `[...]` may appear in buffer text
(render-markdown conceals shortcut-link brackets: `[local]` shows as `local`,
`vercel[bot]` as `vercelbot`). Flaw: soft-wrapped rows of an indented reply
showed `showbreak` at column 0, because `breakindent` ignores inline virtual
text and `showbreak` is one value per window.

**Spike 2 (`statuscolumn` rail).** Moving the rail into a window-local
`statuscolumn` kept every wrapped row's rail at the card's own indent and left
the text area free of inline text on Markdown lines. Headless checks confirmed:
the `statuscolumn` draws with `number`, `relativenumber`, and `signcolumn` off;
`v:virtnum` is positive on wrapped rows and negative on virtual lines;
`nvim_eval_statusline` with `use_statuscol_lnum` sets `g:statusline_winid`;
`line_hl_group` does not reach the `statuscolumn`; a background-only
`CursorLine` is drawn beneath a `line_hl_group`; and the `statuscolumn` only
redraws on cursor movement while `cursorline` is set.

**Spike 3 (reply text indent, decision C1).** The gutter has one width per
window, so it alone cannot move reply text right of root text. Candidates for
shifting reply text by two cells:

| Candidate | First screen row | Wrapped rows | Verdict |
| --- | --- | --- | --- |
| `statuscolumn` content that varies per line, uniform width | not shifted | not shifted | text always starts at the gutter width |
| Inline `virt_text` padding at column 0 | shifted | not shifted (back at the root text column) | partial |
| Inline padding with `virt_text_repeat_linebreak` | shifted | not repeated for inline text | same as above |
| Inline padding with `breakindent` | shifted | `breakindent` ignores inline virtual text | same as above |
| `virt_text_win_col` padding with `virt_text_repeat_linebreak` | covers text | covers text | rejected: hides characters |
| `breakindentopt=list:-1` with a line-number `formatlistpat` | n/a | `\%Nl` never matches (the pattern runs on a single string) | rejected |
| `showbreak` or `breakindentopt=shift` | n/a | one value for every line, root included | rejected |
| Inline padding plus reflowing long reply lines into soft line breaks | shifted | reflowed lines do not wrap | chosen |

Conclusion: Neovim 0.12 has no per-line way to indent soft-wrapped rows except
leading whitespace in buffer text (or a `formatlistpat` match on it), which C1
rules out. Inline padding shifts each reply line's first row, and reflowing
long reply paragraph and list item lines to the window width removes the
wrapped rows for prose. Inline text at the same column is ordered by
`priority` (lowest leftmost, regardless of creation order), so padding at
priority 0 always sits left of render-markdown's own inline decorations
(bullets, heading icons, code language labels); headings, code blocks, lists,
and tables that fit within the text width minus 2 inside a reply sat exactly
two cells right of the same content in a root card. Final rendering:

```text
          Conversation (2 comments)

╭─── @vercel (bot) · 2026-11-30T20:17:00Z (edited) ─────────────────────
│
│    The latest updates on your projects. Learn more about 󰖟 Vercel
│    for GitHub.
│    ╭─────────┬────────────┬───────────┬─────────────────────────╮
│    │ Project │ Deployment │ Actions   │ Updated                 │
│    ├━────────┼━───────────┼━──────────┼━────────────────────────┤
│    │ avandar │ Ready      │ 󰖟 Preview │ Nov 30, 2026 8:21pm UTC │
│    ╰─────────┴────────────┴───────────┴─────────────────────────╯
╰───────────────────────────────────────────────────────────────────────
  ╭─── ↳ @pablo · 2026-11-30T20:30:00Z · local · unsent ────────────────
  │
  │    Looks good, merging after CI. This reply is a long paragraph
  │    that keeps going so that it has to wrap at least once or twice in
  │    a 72 column terminal window.
  │
  │    ● first point
  │    ● second point that is also fairly long so we can see how a list
  │    item wraps inside a reply card here
  │    ╭───────┬───────╮
  │    │ Check │ State │
  │    ├━──────┼━──────┤
  │    │ CI    │ green │
  │    ╰───────┴───────╯
  ╰─────────────────────────────────────────────────────────────────────
```

The root card's paragraph soft-wraps (its rail continues in the gutter); the
reply's paragraph and list item were reflowed into soft line breaks.

## Approaches Considered for the Left Rail

1. **Inline virtual text rail plus `showbreak` (spike 1):** rejected. One
   window-wide `showbreak` cannot put the continuation rail at both the root
   indent and the reply indent.
2. **Real indentation in buffer text:** rejected by C1 and A1. Indenting
   Markdown changes its meaning (four spaces is a code block).
3. **Window-local `statuscolumn` rail (chosen):** evaluated per screen row, so
   wrapped rows and virtual lines inside a card get the rail at the card's
   indent, with no inline text on Markdown lines.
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
| Body (0 or more) | the rendered Markdown body (reply: reflowed, see 6) | `inner` | card background |
| Trailing blank | blank | `inner` | card background (render-markdown draws a closing table border here) |
| Reactions (0 or 1) | blank | `inner` | card background, inline reaction text |
| Bottom edge | blank | `bottom` | overlay rule, no background |

- After a thread's last card, one plain blank line separates it from the next
  thread. Root and replies of the same thread need no extra blank: the bottom
  edge line already is one.
- The body is `comment_text.render_body(message.body)` split on newlines with
  no added indentation.
- **Unclosed blocks:** a blank line does not end a fenced code block or a raw
  `<pre>`, `<textarea>`, `<script>`, or `<style>` block, so a body whose last
  one never closes would swallow every later card.
  `comment_text.close_unterminated_blocks(lines)` appends a matching closing
  fence (CommonMark rules: up to three spaces of indent, three or more
  backticks or tildes, a backtick fence's info string has no backtick, the
  closer uses the same character and is at least as long) or the raw block's
  closing tag (the opener may be indented up to three spaces), each at the
  opener's indent. GitHub renders each comment on its own, so this matches
  what the author saw. The PR description at the top of the same buffer goes
  through the same function.

### 2. Header line

`card_header.create_card_header_from_message(message, opts)` returns `{ text, spans }`:

- `↳ ` (reply only, `AvaReviewCommentReplyRail`), then `@login` (`AvaReviewAuthor`), then
  ` · created` plus ` (edited)` when `updated ~= created` (`AvaReviewMuted`).
- A sync tag after ` · `: `draft`, `queued`, `sending` (`AvaReviewThreadDraft`) or
  `failed` (`AvaReviewThreadFailed`). Published messages have none.
- On a local thread's root card, its tags after ` · `: `local`,
  `local · unsent`, `local · sent #N`, or `local · answered`, then `promoted`
  (each `AvaReviewThreadLocal`). `threads.create_local_tags_from_thread(thread)`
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

- `syncError`: `error: <one_line(syncError)>` in `AvaReviewError`.
- `recoverableBody`: `concurrent edit on GitHub won; press e to recover your
  offline text` in `AvaReviewThreadDraft` (the brackets of the old wording are gone).
- Reactions: `threads.build_reactions_line(reactions)` (`👍 2*  👀 1`) in
  `AvaReviewReactionActive`, placed after the trailing blank so it never sits where
  render-markdown draws a table's bottom border.

On a reply line, the note chunk follows the reply indent chunk in the same
inline extmark, so a note is indented with its card.

### 4. Card chrome as extmark specs

The pure layout records chrome in two new layout fields that
`create_message_layout` initializes for every layout:

- `layout.extmarks`: `{ line (0-based), col, opts }` specs for
  `nvim_buf_set_extmark`:
  - `line_hl_group` (`AvaReviewCommentCard` or `AvaReviewCommentReplyCard`, priority 10;
    superseded by the background-only `AvaReviewCommentCardLine` and
    `AvaReviewCommentReplyCardLine`)
    on every `top` and `inner` line;
  - on the header, an `eol` rule (`─` repeated `rule_width` times) in the
    gutter group, drawn after Neovim's one-cell end-of-line gap;
  - on the bottom edge, an `overlay` rule in the rail group, which Neovim draws
    after any inline text at column 0, so it continues the edge;
  - one inline extmark per line that needs one (priority 0): the reply indent
    chunk (see 5) and/or a note or reaction chunk.
- `layout.card_lines`: `{ [line_number] = { part, is_reply } }` for every card
  line, read by the gutter.

`rule_width` is `vim.o.columns`, the widest a window can be; Neovim clips both
rules at the window edge.

### 5. The gutter and the reply indent

> Superseded: the reply prefix is now `  ╭─ `, `  │  `, and `  ╰──` in the
> gutter alone, with no inline chunk, and reply text sits at the root text
> column.

`card_gutter` holds the root card's five-cell prefix for each part. A reply
card's prefix is the same shape shifted right by `REPLY_INDENT = 2`, seven
cells wide: the `statuscolumn` (exactly `GUTTER_WIDTH = 5` cells) draws its
first five cells, and an inline chunk at column 0
(`create_reply_indent_chunk(part)`) draws the last two on each line's first
screen row.

| Row | Root (gutter) | Reply (gutter + inline chunk) |
| --- | --- | --- |
| Header, first row | `╭─── ` | `  ╭──` + `─ ` |
| Inner, first row | `│    ` | `  │  ` + `  ` |
| Bottom edge | `╰────` | `  ╰──` + `──` |
| Header or inner, wrapped rows and virtual lines | `│    ` | `  │  ` (no inline chunk) |
| Outside a card, or a bottom edge's wrapped or virtual rows | five blanks | five blanks |

- Rails and corners use the derived gutter group (rail foreground on card
  background); bottom edges use the plain rail group; the reply's leading
  indentation and blank gutters use `Normal`. Inline chunks use the gutter
  group (header), the card group (inner), or the rail group (bottom).
- **Cursor marker:** a background-only `CursorLine` is drawn beneath the card
  background, so inside a card the current line would be invisible. When the
  window has `cursorline` set, the gutter draws the cursor line's rail heavy
  (`┃`, and `┎` on a header row). The `statuscolumn` is redrawn on cursor
  movement only while `cursorline` is set, so the marker follows the same
  switch the reviewer already uses.
- `lua/ava-review/views/conversation/gutter.lua` owns the runtime side: a registry
  from buffer to `card_lines` (`attach` on every paint, `detach` on
  `BufWipeout`), `render()` (the `statuscolumn` entry point, which reads
  `g:statusline_winid`, `v:lnum`, and `v:virtnum` and returns a blank gutter
  when the window is gone), and `measure_text_width(buf)` (the window width
  minus the gutter, for reflow, measured from the current window when it shows
  the buffer, then a non-floating window in the current tab page, then any
  window).

### 6. Reply reflow

> Superseded: reply bodies are no longer reflowed, and `reflow_markdown_lines`
> and `separate_tables` were removed.

`comment_text.reflow_markdown_lines(lines, width)` (pure) splits long lines at
spaces so each piece fits `width` display cells. Every split becomes a soft
line break, so the Markdown means the same:

- Only paragraph and list item lines are split. Lines in fenced code, tables
  (a line with any `|` and every line after it until a blank line, since GFM
  table rows continue without pipes), raw `<pre>`, `<textarea>`, `<script>`,
  and `<style>` blocks (until the line with the closing tag), `$$` math blocks
  (until the closing `$$`), headings, block quotes, HTML, link reference
  definitions, thematic breaks or setext underlines, and indented lines are
  kept whole, as is any line when `width` is under 20.
- A break never comes before a word that could start a block (anything not
  starting with a letter, a digit, a non-ASCII character, `(`, `"`, `'`, or
  `!`, and any `1.` / `1)` style number), never inside an inline code span,
  never right after a word ending in `\` (that would become a hard line
  break), and never before the second word, or before the first word after a
  task list checkbox (so a list marker or checkbox is never left alone). A list
  item's later pieces are lazy continuation lines.
- Spacing inside a piece is kept, and the last piece keeps the line's trailing
  spaces (a hard line break stays one).

Card layout applies it only to reply bodies, with
`width = text_width - REPLY_INDENT`, where `text_width` comes from
`measure_text_width` at draw time (no reflow when the buffer has no window).

### 7. Resize relayout and cursor anchoring

> Superseded in part: the relayout now runs on `VimResized` (and
> `BufWinEnter`) only when `columns` grew past the rule width, to redraw the
> rules. Cursor anchoring stays, for refreshes that change the cards above
> the cursor.

Reflow depends on the window width, so the conversation keeps the threads it
last drew (`state.threads`), records `layout.text_width`, and on `WinResized`
redraws from the cached threads (no RPC) when the measured width changed. The
handler does not read `v:event`, so specs can fire it with
`nvim_exec_autocmds`. A cached read-only view does the same check when shown.

Because a relayout changes how many lines a reply has, `paint_buffer` now
keeps each window's cursor on the same message: a cursor inside a message
range returns to that message's range at the same offset (clamped to its last
line); a cursor outside every range keeps its line number, clamped, as before.

### 8. Window options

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
it.

### 9. Highlight groups

Defined in `lua/ava-review/highlights/init.lua`:

| Group | Default | Purpose |
| --- | --- | --- |
| `AvaReviewCommentCard` | link `NormalFloat` | root card background |
| `AvaReviewCommentReplyCard` | link `AvaReviewCommentCard` | reply card background (same by default, overridable) |
| `AvaReviewCommentRail` | link `DiagnosticInfo` | root rail, edges, and rules |
| `AvaReviewCommentReplyRail` | link `DiagnosticOk` | reply rail, edges, rules, and the `↳` marker |
| `AvaReviewCommentGutter` | derived | `AvaReviewCommentRail` foreground on `AvaReviewCommentCard` background |
| `AvaReviewCommentReplyGutter` | derived | `AvaReviewCommentReplyRail` foreground on `AvaReviewCommentReplyCard` background |

A `statuscolumn` item takes exactly one highlight group and cannot stack two,
so the gutter groups are derived (`create_gutter_highlight_from_rail_and_card`, foreground
and `ctermfg` from the rail, background and `ctermbg` from the card) and
recomputed by `define_highlights`, which already runs on every `ColorScheme`.
Users override the four source groups. When a colorscheme gives `NormalFloat`
no background, cards keep their rails and edges without a fill.

### 10. Message ranges and actions

Each card's range runs from its header through its bottom edge, recorded by a
shared `popup_layout.add_message_range(layout, thread, message, first_line)`
that the plain popup path uses too. The blank line between threads belongs to
no range, so `find_message_at_line` resolves it to the preceding message, as
the blank after each boxed message did before. `ava-review.views.conversation.actions`
does not change.

### 11. Modules

| File | Status | Responsibility |
| --- | --- | --- |
| `lua/ava-review/render/comment_text/` | modified (split from `comment_text.lua`) | `close_unterminated_blocks` (`block_state.lua`), `separate_tables` (`tables.lua`), `reflow_markdown_lines` (`reflow.lua`); loses `build_box_lines` and its helpers |
| `lua/ava-review/render/threads/card_header.lua` | new | pure header text and highlight spans |
| `lua/ava-review/render/threads/card_gutter.lua` | new | pure gutter text, reply indent chunks, widths, card group names |
| `lua/ava-review/render/threads/card_layout.lua` | new | pure card lines, card parts, extmark specs, reply reflow, and range |
| `lua/ava-review/render/threads/popup_layout.lua` | modified | layout gains `extmarks` and `card_lines`; shared `add_message_range`; boxed path removed |
| `lua/ava-review/render/threads/init.lua` | modified | `create_local_tags_from_thread`, `append_card_message`; `append_formatted_message` loses `opts` |
| `lua/ava-review/views/conversation/gutter.lua` | new | gutter registry, `statuscolumn` entry, text width, window options |
| `lua/ava-review/views/conversation/layout.lua` | modified | threads as cards, PR body fence closing, paints extmarks, attaches the gutter, anchors cursors |
| `lua/ava-review/views/conversation/init.lua` | modified | applies window options, caches threads, relayouts on `WinResized`, detaches on wipe |
| `lua/ava-review/highlights/init.lua` | modified | card groups and derived gutter groups |

### 12. Removing the ASCII box

`build_box_lines`, `pad_display`, `append_segment_rows`, the `wrap_text`
import, `message_segments`, `append_boxed_message`, and the `box`, `width`,
`indent`, and `local_badge` options go away. A grep confirms the conversation
layout and `tests/lua/comment_text_spec.lua` are the only users.

## Limitations

- **Reply lines that cannot be reflowed still soft-wrap, and their wrapped rows
  start two cells left of the line's first row** (at the root text column),
  still beside the reply rail. That covers table rows wider than the window,
  fenced or indented code, headings, block quotes, HTML lines, a single word or
  URL longer than the width, and the rare line whose only break points come
  before block-start words. Neovim 0.12 offers no per-line continuation indent
  without leading buffer whitespace (spike 3).
- **Reflow measures raw text**, so a reply line with a long link that
  render-markdown conceals can end visibly short of the window edge.
- **Reply buffer text gains line breaks** where it was reflowed: the Markdown
  means the same, but yanking a reply copies the shorter lines. Edits (`e`)
  still use the message body from the engine.
- A list item's reflowed pieces are lazy continuation lines, so they line up
  under the bullet, not under the item's text.
- **render-markdown virtual lines inside reply cards are not shifted by the
  inline padding.** Rows wider than the window that render-markdown conceals
  and redraws (for example a table row with a long link) and wrapped-cell
  tables sized to the full window width draw two cells left of the reply text
  and may wrap their right border. A table's top border is the exception: a
  reply gets a blank line before each table that follows a non-blank line
  (`comment_text.separate_tables`, same GFM meaning), so the border overwrites
  that real line instead of drawing a virtual one.

## Testing

- `tests/lua/comment_text_spec.lua`: fence closing; reflow (paragraphs, list
  items, task checkboxes, block-start words, code spans, backslashes, hard
  breaks, spacing, kept lines, table continuation, raw HTML and math blocks,
  narrow widths, long tokens, no mutation).
- `tests/lua/threads_render_spec.lua`: `create_local_tags_from_thread`; the
  existing badge assertions guard the rebuilt `build_local_badge_from_thread`.
- `tests/lua/highlights_spec.lua`: links and derived gutter groups.
- `tests/lua/comment_cards_spec.lua` (new, pure): headers, gutter strings and
  reply indent chunks, card lines and parts, extmark specs, ranges, empty
  bodies, unclosed fences, reply reflow, bot logins, and no `[` in buffer text.
- `tests/lua/conversation_gutter_spec.lua` (new, headless window):
  `nvim_eval_statusline` per line, cursor marker, detach, text width, option
  locality, and screen reads (`screenstring`) of painted conversations in a
  40-column window: reply header `  ╭─── ↳ @bob`, reflowed reply rows all
  starting `  │    `, both bottom edges reaching the window edge, and an
  unbreakable reply line whose wrapped row starts `  │  ` (the limitation).
- `tests/lua/conversation_view_spec/`: box assertions replaced by card
  assertions, badges and notes read from header text and virtual text, a
  main-window round trip proving options stay local, and a resize that
  reflows a reply and keeps the cursor on its message.

## Documentation

`docs/architecture.md` (the `ava-review.render.comment_text`, `ava-review.render.threads`,
`ava-review.views.conversation`, and `ava-review.highlights` rows, plus the spec list),
`docs/decisions.md` (a new decision entry), and `README.md` (the highlight
groups paragraph) are updated in the same branch.

## Risks and Mitigations

- **Another plugin sets `statuscolumn` on `BufWinEnter`.** The conversation sets
  its options after `nvim_win_set_buf`, so it wins for its own buffer.
- **Another plugin's inline text at column 0 with priority 0** (for example
  render-markdown's opt-in `indent` feature) may tie with the reply padding.
  Default render-markdown settings use higher priorities.
- **`NormalFloat` equals `Normal` in some colorschemes.** Cards still have rails
  and edges; users can override `AvaReviewCommentCard`.
- **A raw HTML block of types 1 to 5 (`<script`, `<style`, `<pre` left open)
  ignores blank lines.** `render_body` converts paired tags and drops comments,
  so this needs a malformed body; noted, not handled.
- **Footer hints still use `[c]omment` brackets** that render-markdown
  conceals. Pre-existing and outside cards; listed as a follow-up.

## Follow-ups (out of scope)

- Strip link reference definitions such as Vercel's `[vc]: #...` from rendered
  bodies.
- Replace the footer's `[x]` hint brackets in Markdown buffers.
