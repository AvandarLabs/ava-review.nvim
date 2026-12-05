# PR Conversation Comments Drawn as Cards Whose Edges Are Not Part of the Markdown Text, with Reply Cards Indented Two Cells

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>25</td><td>Insertions (+)</td><td>2,003</td></tr>
> <tr><td>Added</td><td>11</td><td>Deletions (-)</td><td>253</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+1,750</td></tr>
> </table>

</small>

## 1. Purpose

The Diff summary<sup>G4</sup> + Conversation buffer that `:AvaReview conversation` opens is a Markdown buffer, and most reviewers have render-markdown.nvim draw it. jpr drew each top-level PR comment inside an ASCII box typed into that buffer: a `|` at both ends of every row, a row of underscores above and below, and every row hard-wrapped to the box width. render-markdown.nvim parsed the box characters as Markdown, together with the comment inside them. A comment holding a benchmark table showed raw pipes instead of a table, because every boxed row parsed as one more table row; the underscore row above each top-level box drew as a horizontal rule; long links were cut in half by the hard wrap; and a reply in a local thread<sup>G11</sup>, indented four spaces to sit under the thread's<sup>G23</sup> first comment, rendered as a code block with its bold and links shown as raw syntax. Reviewers could not read a table in any PR conversation comment, or links and emphasis in a reply.

This change:

- Draws each comment as a card<sup>G2</sup> whose edges and background Neovim draws outside the buffer text, so the comment renders as Markdown again (§4).
- Draws each reply in a local thread<sup>G11</sup> as a card<sup>G2</sup> two cells right of the thread's<sup>G23</sup> first comment, with long lines split to stay inside it (§5).
- Closes code blocks a comment leaves open and adds a blank line before tables in replies, so each comment's Markdown is drawn inside its own card<sup>G2</sup> (§6).

## 2. Background technical context

```text
lua/ava-review/
├── session/
├── views/conversation/          (changed)
│   ├── layout.lua               (changed)
│   ├── gutter.lua               (new)
│   └── actions.lua
├── render/
│   ├── threads/                 (changed)
│   │   ├── card_layout.lua      (new)
│   │   ├── card_gutter.lua      (new)
│   │   └── popup_layout.lua     (changed)
│   └── comment_text/            (changed)
└── highlights/                  (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| `ava-review.session` | One review per Neovim tab, including the `ava-review serve` engine<sup>G5</sup> process it starts. Its `request` sends JSON-RPC requests such as `threads`, which returns the PR's comment threads<sup>G23</sup>. |
| `ava-review.views.conversation` | The view `:AvaReview conversation` opens: one buffer with the Diff summary<sup>G4</sup> at the top and the PR's top-level comments below it. It fetches the threads<sup>G23</sup> through `ava-review.session`. |
| `layout` | Builds the conversation buffer's lines from the threads<sup>G23</sup> (`create_layout_from_threads`, pure), and writes them and their extmarks<sup>G6</sup> into the buffer (`paint_buffer`). |
| `gutter` | Owns the conversation window's `statuscolumn`, which draws each card's<sup>G2</sup> rail<sup>G12</sup>, and measures the window's text width that reply reflow<sup>G14</sup> uses. |
| `actions` | The conversation's comment keys (`r` reply, `e` edit, `d` delete, and the rest). Each finds the comment under the cursor through the layout's<sup>G9</sup> `message_ranges`. |
| `ava-review.render.threads` | Pure builders that turn review threads<sup>G23</sup> into what jpr draws: diff signs, `:AvaReview expand` lines, thread popup<sup>G24</sup> lines, and now conversation cards<sup>G2</sup>. Nothing in it touches a window or buffer. |
| `card_layout` | Appends one comment to a layout<sup>G9</sup> as a card<sup>G2</sup>: its buffer lines, a card part<sup>G3</sup> per line in `card_lines`, and extmark<sup>G6</sup> specs for the background, rules, status notes<sup>G19</sup>, and reactions. |
| `card_gutter` | Returns the rail<sup>G12</sup> characters and colour for one screen row<sup>G16</sup> of a card<sup>G2</sup>, and a reply's inline indent chunk. `gutter` calls it for every row Neovim draws. |
| `popup_layout` | Builds the floating thread popup's<sup>G24</sup> lines, and the shared layout<sup>G9</sup> buffer (`create_message_layout`) whose `message_ranges` the popup and the conversation both use. |
| `ava-review.render.comment_text` | Pure conversion of a GitHub comment body into the Markdown lines jpr shows, for example HTML links into Markdown links. A single file before this change, now a directory. |
| `ava-review.highlights` | Defines the `AvaReview*` highlight groups through `define_highlights`, and runs it again on every `ColorScheme` event. |

</small>

## 3. Shape of the solution

This section names the moving parts and the path a comment takes from the engine<sup>G5</sup> to the screen; §4 to §6 each take one part in depth. The change keeps one rule throughout: the buffer holds only Markdown the comment author wrote (plus a header line per comment, blank lines, and the code-block closers §6.1 appends), and everything that makes a card<sup>G2</sup> look like a card is drawn by Neovim on top of that text, where the Markdown parser never sees it.

Three kinds of decoration draw the card<sup>G2</sup>:

- **Extmarks<sup>G6</sup> draw the card's<sup>G2</sup> background, its two horizontal rules, and its status notes<sup>G19</sup> and reactions.** They set a background colour on every card line except the bottom one, draw the horizontal rule at the end of the header line and on the bottom line, and put status notes and reactions on blank card lines as virtual text<sup>G26</sup>.
- **A window-local `statuscolumn` draws the card's<sup>G2</sup> left edge, the rail<sup>G12</sup>, in the five columns to the left of the text.** Neovim evaluates the `statuscolumn` once for every screen row<sup>G16</sup>, including the extra rows a long line wraps onto, so a wrapped row keeps its rail.
- **Inline virtual text<sup>G26</sup> at column 0 of each reply line shifts a reply card<sup>G2</sup> two cells right.** It adds two more cells of rail<sup>G12</sup> and background in front of the line's text.

```mermaid
%%{init: {'flowchart': {'wrappingWidth': 260, 'rankSpacing': 28}}}%%
flowchart TD
    rpc["threads request to the engine returns the PR's threads"]
    view["conversation view (jpr.views.conversation) caches the threads and measures the window's text width"]
    builder["layout builder (create_layout_from_threads) appends one card per comment<br/>(the code calls<br/>a comment a message)"]
    card["card_layout.append_card builds the header, body lines, and closing lines of one card"]
    text["comment_text turns the body into Markdown lines: closes unclosed code blocks, adds a blank line before tables in replies, splits long reply lines"]
    out["layout: buffer lines, highlight spans, extmark specs, card_lines, message_ranges"]
    paint["paint_buffer writes the lines, places the extmarks, and hands card_lines to the gutter"]
    gutter["conversation gutter keeps card_lines per buffer"]
    nvim["Neovim evaluates the statuscolumn for each screen row"]
    rail["card_gutter.build_gutter_text returns that row's rail characters and colour"]
    rpc --> view --> builder --> card
    card -- "body lines go through" --> text
    card -- "writes into" --> out
    out --> paint --> gutter
    nvim -- "asks for one row" --> gutter
    gutter -- "looks up the row's card part" --> rail
```

> *Layout<sup>G9</sup> building stays pure: everything between the conversation view and `paint_buffer` returns data, and only the view (which measures the window), the painter, and the gutter<sup>G7</sup> touch Neovim. The rail<sup>G12</sup> is not stored anywhere; it is recomputed from `card_lines` every time Neovim draws a row.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **card_lines** | A table from buffer line number to that line's card part<sup>G3</sup> (`top`, `inner`, or `bottom`) and whether the card<sup>G2</sup> is a reply. |
> | **message_ranges** | The first and last buffer line of each comment, which the conversation's keys (`r`, `e`, `d`) use to find the comment under the cursor. |
> | **statuscolumn** | The Neovim window option whose expression draws the five columns left of the text, where the rail<sup>G12</sup> is drawn. |

The three strands depend on each other in order. §4 defines the card<sup>G2</sup> for every comment. §5 builds reply cards on top of it, and its reflow<sup>G14</sup> is the only reason the layout<sup>G9</sup> needs to know the window width. §6 makes the body text safe to place inside a card, and its table separation exists only because of how §5 shifts replies.

## 4. Each comment is its Markdown lines in the buffer, plus card edges and background that Neovim draws outside the buffer text

This strand replaces the ASCII box; it answers what one card<sup>G2</sup> is made of and who draws each piece.

### 4.1 A card is a header line, the comment's own lines, and blank lines that carry status notes, reactions, and the bottom edge

Every comment becomes the same sequence of buffer lines. Only the header and the body hold text; every other card<sup>G2</sup> line is blank in the buffer, so the Markdown parser always sees a blank line between two cards and never joins one comment's paragraph or list to the next.

![The top of the conversation buffer: the Diff summary and one GitHub comment drawn as a card](2026-11-30_conversation-comment-cards-assets/card-root-lettered.png)

> *Rendered by the branch's layout<sup>G9</sup> and painter in Neovim 0.12 with render-markdown.nvim, from fixture comments. The table inside alice's comment renders as a table inside the card<sup>G2</sup>.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **A** | Diff summary<sup>G4</sup>: the PR's title, branches, and description at the top of the buffer. |
> | **B** | Header line: real buffer text, `@login · time`, with the top rule<sup>G1</sup> drawn after it. |
> | **C** | Rail<sup>G12</sup>: the card's<sup>G2</sup> left edge, drawn in the `statuscolumn`. |
> | **D** | Card<sup>G2</sup> background, set on every card line except the bottom one. |
> | **E** | Reactions, drawn as virtual text<sup>G26</sup> on a blank card<sup>G2</sup> line. |
> | **F** | Bottom rule<sup>G1</sup>, drawn over the card's<sup>G2</sup> last, blank, line. |

![A local thread with two replies drawn as indented cards](2026-11-30_conversation-comment-cards-assets/card-replies-lettered.png)

> *The same buffer further down, with the cursor in claude's reply. The reply's long paragraph is split into three buffer lines, all starting right of the reply's rail<sup>G12</sup>.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **A** | Tags<sup>G22</sup>: a local thread's<sup>G11</sup> agent delivery state (`local · answered`). A sync state<sup>G21</sup> such as `draft` is a tag too. |
> | **B** | Reply marker `↳` at the start of a reply's header. |
> | **C** | Heavier rail<sup>G12</sup> (`┃`) on the line that holds the cursor. |
> | **D** | Reply rail<sup>G12</sup>, two cells right of the first comment's rail and in a different colour. |

| Card line | Buffer text | Card part | What draws on it |
| --- | --- | --- | --- |
| Header | `@login · created (edited) · tags`, with `↳ ` first on a reply | `top` | Card<sup>G2</sup> background, coloured spans for the login, time, and tags<sup>G22</sup>, the top rule<sup>G1</sup> at the end of the line |
| Status note<sup>G19</sup> (none, one, or two) | blank | `inner` | Card<sup>G2</sup> background, the sync error<sup>G20</sup> or the "press e to recover your offline text" status note<sup>G19</sup> as virtual text<sup>G26</sup> |
| Spacer, only when the body is not empty | blank | `inner` | Card<sup>G2</sup> background |
| Body (any number) | The comment body as Markdown | `inner` | Card<sup>G2</sup> background |
| Trailing blank | blank | `inner` | Card<sup>G2</sup> background; render-markdown draws a table's bottom border here when the body ends in a table |
| Reactions (none or one) | blank | `inner` | Card<sup>G2</sup> background, the reaction pills as virtual text<sup>G26</sup> |
| Bottom edge | blank | `bottom` | The bottom rule<sup>G1</sup>, no background |

The builder records this as data rather than painting it. `card_layout.append_card` appends the lines to the shared layout<sup>G9</sup> table, adds one entry to `layout.card_lines` per line, and adds extmark<sup>G6</sup> specs to `layout.extmarks`, which `create_message_layout` now initialises for every layout:

**File: `lua/ava-review/render/threads/card_layout.lua`**

```lua {4-6}
local function add_card_line(layout, card, text, part, note_chunk)
    layout.add(text)
    local line_number = #layout.lines
    layout.card_lines[line_number] = { part = part, is_reply = card.is_reply }
    if part ~= "bottom" then
        add_extmark(layout, line_number, { line_hl_group = card.groups.card, priority = CARD_PRIORITY })
    end
    add_inline_chunks(layout, card, line_number, part, note_chunk)
    return line_number
end
```

Every card<sup>G2</sup> line goes through this one function, so a line can never carry a background without also being in `card_lines`, which is what keeps the rail<sup>G12</sup> (§4.2) and the background in step. After the last line, `append_card` records the comment's range from the header through the bottom edge in `message_ranges`, the same structure the floating thread popup<sup>G24</sup> (`gt` on a commented line) uses, so `r`, `e`, `d`, `p`, `s`, `+`, and `X`, typed or clicked in the key-hint line at the bottom of the buffer, find the comment under the cursor on any card line, the header included.

Status notes<sup>G19</sup> and reactions are not Markdown, so they never enter the buffer. Each sits on its own blank card<sup>G2</sup> line as inline virtual text<sup>G26</sup>: placed on a blank line, it cannot be mistaken for comment text by the Markdown parser, and it still wraps with the window. Reactions come after the trailing blank on purpose, so they never land on the line where render-markdown draws a closing table border.

![A failed comment card with its two status notes](2026-11-30_conversation-comment-cards-assets/card-notes.png)

> *A comment whose last edit failed to reach GitHub. Both status notes<sup>G19</sup> are virtual text<sup>G26</sup> on blank card<sup>G2</sup> lines above the body, so the body below them is the only Markdown in the card.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **A** | Sync error<sup>G20</sup> status note<sup>G19</sup>, the error GitHub returned for the last send. |
> | **B** | Recover status note<sup>G19</sup>, shown when a concurrent edit on GitHub replaced the text written offline. |

### 4.2 The card's left edge (the rail) is drawn on every screen row, wrapped rows included, by a `statuscolumn` set only where the conversation buffer is shown

A rail<sup>G12</sup> drawn as inline virtual text<sup>G26</sup> at column 0 shows on a line's first screen row<sup>G16</sup> only; the rows a long line wraps onto start at the window's left edge with nothing in front of them. The `statuscolumn` option does not have this gap, because Neovim evaluates it once per screen row and passes the row's position in `v:lnum` (the buffer line) and `v:virtnum` (0 for the first row, positive for a wrapped row, negative for a virtual line<sup>G25</sup> above it) [1].

`ava-review.views.conversation.gutter` owns the expression. `paint_buffer` calls `gutter.attach(buf, layout.card_lines)` after every paint, and `gutter.render()`, the function the `statuscolumn` expression calls, looks up the row's card part<sup>G3</sup> and hands it to the pure `card_gutter.build_gutter_text`:

**File: `lua/ava-review/render/threads/card_gutter.lua`**

```lua {5,13-14}
local ROOT_PREFIXES = { top = "╭─── ", inner = "│    ", bottom = "╰────" }
local HEAVY_PREFIXES = { top = "┎─── ", inner = "┃    " }
...
local function pick_row_part(part, virtnum)
    if virtnum == 0 then
        return part
    end
    return part ~= "bottom" and "inner" or nil
end

function M.build_gutter_text(card_line, opts)
    ...
    local is_heavy = options.is_cursor_line == true and virtnum >= 0
    local prefix = (is_heavy and HEAVY_PREFIXES[part]) or ROOT_PREFIXES[part]
    ...
end
```

| Card part of the buffer line | First screen row (`v:virtnum` = 0) | Wrapped row (`v:virtnum` > 0) | Virtual line (`v:virtnum` < 0) |
| --- | --- | --- | --- |
| `top` (header) | `╭─── ` | `│    ` | `│    ` |
| `inner` | `│    ` | `│    ` | `│    ` |
| `bottom` | `╰────` | blank | blank |
| Not in a card<sup>G2</sup> | blank | blank | blank |

The highlighted `virtnum == 0` test is what lets the rail<sup>G12</sup> continue down a wrapped header or body line: only the first row of the header gets the corner, and every later row of any card<sup>G2</sup> line except the bottom gets a plain rail. render-markdown draws a table's top border as a virtual line<sup>G25</sup> when the table follows a line of text, and that row gets the rail too.

Two details concern how the rail<sup>G12</sup> is highlighted:

- **The rail's<sup>G12</sup> two `statuscolumn` highlight groups are computed from the card<sup>G2</sup> and rail colours, not linked to an existing group.** The rail needs the rail colour as foreground on the card colour as background, and a `line_hl_group` background never reaches the `statuscolumn`. `ava-review.highlights` therefore computes `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter` from the four source groups each time `define_highlights` runs, which includes every `ColorScheme` event. Users restyle cards through the source groups `AvaReviewCommentCard`, `AvaReviewCommentReplyCard`, `AvaReviewCommentRail`, and `AvaReviewCommentReplyRail`; overriding a derived group is overwritten on the next colorscheme change.
- **The cursor line gets a heavier rail<sup>G12</sup>.** Neovim draws a background-only `CursorLine` beneath the card<sup>G2</sup> background, so on a card line the cursor line is invisible. While `cursorline` is set, the highlighted `is_heavy` branch swaps the light rail for `┃` and the corner for `┎` on the cursor's line.

The view sets the `statuscolumn` and the options a card<sup>G2</sup> view needs (`wrap`, `linebreak`, `breakindent`, `showbreak=NONE`, no line numbers, sign column, or fold column) with `scope = "local"` in `gutter.apply_window_options`, called right after `show()` puts the conversation buffer in the main window. Neovim keeps local window options per buffer shown in that window, so when the same main window later shows a file or a diff, that buffer gets its own options back and no rail<sup>G12</sup>.

### 4.3 Header tags are plain text without square brackets

The old box showed tags<sup>G22</sup> as `[draft]` or `[local · unsent]`. In a Markdown buffer, `[draft]` is a shortcut reference link<sup>G17</sup>, and render-markdown conceals its brackets, so the tag read as a stray word, and a bot login such as `vercel[bot]` showed as `vercelbot`. `card_header.create_card_header_from_message` writes tags after a ` · ` separator instead (`@pablo · 2026-11-29T09:00:00Z · draft · local · unsent`) and shows `name[bot]` as `name (bot)`.

The tags<sup>G22</sup> stay real buffer text rather than end-of-line virtual text<sup>G26</sup> because Neovim clips end-of-line virtual text at the window edge and never wraps it, so in a narrow window a `failed` tag would vanish. As text, the header wraps like any other line and can be searched. Views outside the conversation buffer that show a thread's<sup>G23</sup> comments keep their bracketed badges, such as `[draft]`. A local thread's<sup>G11</sup> tags come from the new bracket-free `threads.create_local_tags_from_thread`, which the bracketed `build_local_badge_from_thread` now wraps, and the sync labels (`draft`, `queued`, `sending`, `failed`) come from one table, `card_header.SYNC_TAGS`, which those views also read.

## 5. Reply cards are shifted two cells right, and long reply lines are split so their wrapped rows stay inside the card

This strand builds on the card<sup>G2</sup> from §4; it answers how a reply's text, not only its rail<sup>G12</sup>, moves right without adding spaces to the buffer. Replies appear only in local threads<sup>G11</sup>: GitHub's PR conversation is flat, so the engine<sup>G5</sup> turns each GitHub comment into a thread<sup>G23</sup> of its own, while a local thread collects the reviewer's follow-ups (`r`) and the coding agent's answers under its first comment.

### 5.1 A reply's two-cell shift is drawn partly in the `statuscolumn` and partly by inline virtual text at column 0 of each reply line

Leading spaces would be the obvious way to indent a reply, and Markdown rules them out: four leading spaces turn a paragraph into a code block, which is exactly how the old box broke replies. The gutter<sup>G7</sup> cannot do it alone either, because a window's `statuscolumn` has one width for every row, so text always starts five cells in.

The change splits the reply card's<sup>G2</sup> five-cell rail<sup>G12</sup> prefix across two places. The gutter<sup>G7</sup> draws two blank cells and the first three cells of the prefix; an inline virtual text<sup>G26</sup> chunk at column 0 of the buffer line draws the last two cells, in the card's colours, and pushes the line's text two cells right:

```text
                 gutter (5 cells)   inline chunk   buffer text
root header      ╭───␣              (none)         @alice · ...
reply header     ␣␣╭──              ─␣             ↳ @bob · ...
reply body row   ␣␣│␣␣              ␣␣             Nice speedup. One thing ...
reply wrapped    ␣␣│␣␣              (none)         row of the same line, two cells left
reply bottom     ␣␣╰──              ──             (bottom rule drawn over the blank line)

␣ = one blank cell
```

**File: `lua/ava-review/render/threads/card_gutter.lua`**

```lua {2}
function M.create_reply_indent_chunk(part)
    local text = vim.fn.strcharpart(ROOT_PREFIXES[part], M.GUTTER_WIDTH - M.REPLY_INDENT)
    return { text, REPLY_CHUNK_GROUPS[part] }
end
```

The chunk is cut from the same `ROOT_PREFIXES` string that the gutter<sup>G7</sup> cuts its first three cells from (on the cursor's line the gutter cuts from the heavy prefix, whose last two cells are the same), so the two halves always join into one prefix. The inline extmark<sup>G6</sup> has priority 0: Neovim orders inline virtual text<sup>G26</sup> at the same column by priority, lowest leftmost, so the padding stays left of render-markdown's own inline decorations such as list bullets and heading icons, and a list or heading in a reply sits exactly two cells right of the same content in a root card<sup>G15</sup>.

The last row of the figure is the problem §5.2 solves. Inline virtual text<sup>G26</sup> at column 0 appears only on a line's first screen row<sup>G16</sup>, and none of `breakindent`, `showbreak`, `breakindentopt`, or `virt_text_repeat_linebreak` can indent the wrapped rows of one line differently from another line in the same window except through leading whitespace in the buffer, which the first paragraph of this section rules out: `breakindent` ignores inline virtual text, and `showbreak` and `breakindentopt` hold one value per window. A reply line that wraps therefore continues two cells left, under the root comment's<sup>G15</sup> text.

### 5.2 Long reply lines are split at spaces into shorter buffer lines that Markdown joins back into the same paragraph

Since a wrapped row<sup>G16</sup> cannot be indented, the change removes the wrapped rows: `comment_text.reflow_markdown_lines` splits each long reply line at spaces into several buffer lines, each short enough to fit beside the reply's rail<sup>G12</sup>. In Markdown, a line break inside a paragraph is a soft line break<sup>G18</sup> and renders as a space [2], so the split changes how the buffer looks and not what it means, provided no new line starts something Markdown would read differently. Root comments<sup>G15</sup> are not reflowed<sup>G14</sup>: their wrapped rows already start under their own text.

The width comes from the window. `gutter.measure_text_width` returns the window width minus the five gutter<sup>G7</sup> cells, and the reply body is reflowed<sup>G14</sup> to that minus the two-cell reply indent, so in an 80-column window reply lines are split to fit 73 cells wherever a split is allowed.

A line is kept whole, whatever its width, when it is part of a block whose meaning depends on its line breaks: fenced code, a table (reflow<sup>G14</sup> treats any line that contains a `|` as the start of one and keeps it and every line after it until the next blank line, so a row without pipes in the middle of a table is kept too, and so is a paragraph line that merely contains a pipe), a raw `<pre>`, `<textarea>`, `<script>`, or `<style>` block, or a `$$` math block. A line is also kept when it is a heading, a block quote, an HTML line, a link reference definition, a thematic break, or indented. Everything else, which is paragraph and list item text, may be split, but only before a word that cannot start a block:

**File: `lua/ava-review/render/comment_text/reflow.lua`**

```lua {2,9}
local function can_start_continuation(word)
    return word:match("^[%w\128-\255%(\"'!]") ~= nil and word:match("^%d+[.)]$") == nil
end
...
local function split_line(line, width)
    ...
    for index, word in ipairs(list_words(line)) do
        ...
        if index >= first_break_index and is_too_wide and can_break_before(word, previous_word, is_in_code) then
            pieces[#pieces + 1] = line:sub(piece_start, previous_word.end_at)
            ...
        end
        ...
    end
    ...
end
```

A split is allowed before a word that starts with a letter, a digit, a non-ASCII character, `(`, a quote, or `!`, and is not a list number such as `1.` or `2)`. Every other start, `-`, `*`, `+`, `#`, `>`, `|`, `<`, a backtick, or `[`, could begin a list item, a heading, a quote, a table row, HTML, code, or a link definition on a new line, so the split moves to a later word. Three more refusals apply. `can_break_before` never splits inside an inline code span (tracked by counting backticks) or right after a word ending in `\` (which would become a hard line break [2]), and the `first_break_index` test in `split_line` never splits before the line's second word or the first word after a task checkbox, since `- ` or `- [ ] ` alone on a line is an empty list item.

Worked example, at a reflow<sup>G14</sup> width of 22 cells:

```text
input:   - Run `just check --all` before you push, then - wait for 1. CI and #review.

output:  - Run `just check --all`          (24 cells)
         before you push, then -           (23 cells)
         wait for 1. CI and #review.       (27 cells)
```

- After `- Run` comes `` `just``, and the line is still under 22 cells. Adding `check` reaches 17 cells, and adding `` --all` `` reaches 24. The split before `` --all` `` is refused twice over: the word starts with `-`, and it is inside the code span that `` `just`` opened. Adding `before` closes the span and reaches 31 cells, and `before` starts with a letter, so the first piece ends after `` --all` ``, two cells over the width.
- The second piece reaches 23 cells at `-`, which is refused because `- wait` on a new line would start a list item. The split falls before `wait`, again one cell over.
- The third piece runs over at `#review.`, which is refused because it starts with `#`, and nothing follows, so the piece ends at 27 cells.

The pieces that exceed the width soft-wrap, and their wrapped rows start two cells left, which is the cost of keeping the Markdown's meaning, listed in §9. At a reflow<sup>G14</sup> width of 30, the same input splits into pieces of 24, 28, and 22 cells, all of which fit.

### 5.3 The conversation redraws when the window's text width changes, and the cursor stays on its comment

Reflow<sup>G14</sup> ties the layout<sup>G9</sup> to a width, so the view now redraws when that width changes. `draw_threads` caches the threads<sup>G23</sup> it drew in `state.threads`, and the layout records the text width it was built for. `redraw_for_width` rebuilds from the cached threads, without asking the engine<sup>G5</sup> again, whenever the measured width differs:

```mermaid
flowchart TD
    resize["WinResized: any window was resized"]
    enter["BufWinEnter on the conversation buffer: shown again by :b, Ctrl-^, or Ctrl-o"]
    show["show() on a read-only session, which has no engine to fetch from"]
    measure["redraw_for_width<br/>measures the text width<br/>of the window showing<br/>the buffer"]
    same{"Same width as the painted layout, or no window shows the buffer?"}
    stop["Do nothing"]
    redraw["draw_threads rebuilds the layout from the cached threads and repaints"]
    resize --> measure
    enter -- "after vim.schedule" --> measure
    show --> measure
    measure --> same
    same -- "yes" --> stop
    same -- "no" --> redraw
```

> *All three triggers end in the same width check, so a resize of an unrelated window costs one width comparison and no redraw.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **show()** | The conversation view's function that puts the conversation buffer in the main window. |
> | **vim.schedule** | Neovim's way to run a function once the current event has finished, here after `BufWinEnter` completes. |

`BufWinEnter` is needed because a resize or a fetch can happen while the buffer is hidden, and `:b` or `<C-^>` brings it back without going through `show()`. The width is measured on the current window when it shows the buffer, and on the first window showing it otherwise.

A repaint replaces every line, and reflow<sup>G14</sup> changes how many lines a reply has, so restoring the cursor's old line number would drop it into a different comment. `paint_buffer` now takes the previous layout<sup>G9</sup> and anchors each window's cursor before repainting:

**File: `lua/ava-review/views/conversation/layout.lua`**

```lua {10-13}
local function find_cursor_anchor(layout, line_number)
    ...
    if line_number == #layout.lines then
        return { kind = "footer" }
    end
    local message_range = render.find_message_at_line(layout, line_number)
    if message_range == nil or line_number < message_range.first then
        return nil
    end
    if line_number <= message_range.last then
        return { kind = "message", message_id = message_range.message_id, offset = line_number - message_range.first }
    end
    return { kind = "after", message_id = message_range.message_id, offset = line_number - message_range.last }
end
```

A cursor inside a comment keeps its comment and its offset from the comment's first line, clamped to the comment's new last line when the comment got shorter. A cursor on the blank line after a comment keeps its distance from that comment's last line, a cursor on the key-hint line at the bottom of the buffer (`[c]omment  [r]eply ...`, which the code calls the footer) stays on that line, and a cursor above every comment (in the Diff summary<sup>G4</sup> at the top) keeps its line number. Measuring a cursor after a comment from that comment, rather than from the end of the buffer, keeps it in place when a newly fetched comment is appended below its card<sup>G2</sup>.

Worked example: a reply card<sup>G2</sup> runs from line 44 to line 48 and the cursor is on line 46, so its anchor is that comment at offset 2. Narrowing the window splits an earlier reply into two more lines, and the same card now runs from line 46 to line 50. The cursor goes to line 48, the same body line of the same comment; restoring the old line number, 46, would have put it on the card's header.

## 6. Comment bodies are adjusted so each body's Markdown is drawn inside its own card

This strand is about the text inside the cards<sup>G2</sup> rather than their decoration: all comments share one Markdown buffer, while GitHub renders each comment on its own, so a body that is fine on GitHub can break every card below it here. Both adjustments live in `ava-review.render.comment_text`, which this change turns into a directory: `body.lua` holds the existing HTML-to-text conversion, minus the box drawing it used to contain; `block_state.lua` holds the code-fence and raw-block state and the block closer of §6.1 built on it; and `tables.lua` and `reflow.lua` hold the new transforms, which reuse that state.

### 6.1 An unclosed code fence or raw HTML block is closed at the end of its body

A blank line does not end a fenced code block, and it does not end a raw `<pre>`, `<textarea>`, `<script>`, or `<style>` block either [2]. The old box could not leak a fence, because its `|` prefix kept a fence line from starting a fence, but the PR description above the comments was raw Markdown already. Once comment bodies are raw Markdown too, a comment whose last code fence is never closed would turn every later card<sup>G2</sup>, header lines included, into code. `close_unterminated_blocks` walks the body line by line with the shared fence and raw-block state and appends the closer that is missing:

**File: `lua/ava-review/render/comment_text/block_state.lua`**

```lua {7-10}
function M.close_unterminated_blocks(lines)
    local state = {}
    for _, line in ipairs(lines or {}) do
        state = M.advance_close_state(state, line)
    end
    local closed = vim.list_extend({}, lines or {})
    if state.fence ~= nil then
        closed[#closed + 1] = state.fence.indent .. string.rep(state.fence.char, state.fence.length)
    elseif state.raw ~= nil then
        closed[#closed + 1] = state.raw.indent .. "</" .. state.raw.tag .. ">"
    end
    return closed
end
```

The state follows CommonMark's rules [2]: a fence opens with up to three spaces of indent and three or more backticks or tildes, a backtick fence's info string may not contain a backtick, and only a fence of the same character and at least the same length closes it. A fence inside a raw block<sup>G13</sup> is text, and a line inside a fence that would open or close a raw block is code. Any of the four closers, `</pre>`, `</textarea>`, `</script>`, or `</style>`, in any letter case, closes any raw block. The closer keeps the opener's indent: for a fence opened inside a list item at two spaces, the closer at two spaces ends the code inside that item, while an unindented closer would end the list item and open a new fence of its own. Every card<sup>G2</sup> body goes through this function, root and reply, and so does the PR description at the top of the same buffer.

Worked example: a body whose last three lines are `- list`, two spaces then ```` ```lua ````, and two spaces then `local x = 1` ends with an open fence opened at two spaces inside the list item. The function appends a fourth line, two spaces then ```` ``` ````, so the code block and the list item both end inside this comment's card<sup>G2</sup>.

### 6.2 Reply bodies get a blank line before a table that follows a paragraph line

render-markdown draws a table's top border on the blank buffer line above the table when there is one, and as a virtual line<sup>G25</sup> above the header row when the table follows a line of text. In a reply card<sup>G2</sup> that matters, because the inline padding<sup>G8</sup> of §5.1 shifts buffer text and never shifts virtual lines: the border would start two cells left of the table it belongs to. `separate_tables` inserts a blank line before such a table so the border lands on a real line inside the reply.

The insertion must not change how GitHub-flavoured Markdown reads the body. The function relies on a paragraph line directly followed by a table reading as the same paragraph and table that a blank line between them gives, and it leaves alone the three situations where that does not hold:

- **The run of lines since the last blank line holds a list item, a block quote, or an indented line.** The table's header row could then be a lazy continuation<sup>G10</sup> of that item or quote, and a blank line would change which block the row belongs to.
- **The run holds a line starting with `<`.** An HTML block runs until a blank line, so the following rows are raw HTML, not a table.
- **The table is inside fenced code or a raw block<sup>G13</sup>, or follows another table in the same run.** Rows of a table are never separated from each other.

In these situations no blank line is inserted, so any table render-markdown draws there keeps its virtual-line top border, two cells left of the reply's text. The function narrows the misaligned border to them rather than removing it.

Worked example: `Numbers:` followed directly by `| a | b |` and `| --- | --- |` gets a blank line between `Numbers:` and the header row. `- item` followed directly by `| c | d |` and `| --- | --- |` is left as it is. A table is recognised only when the line after its header row is a delimiter row with the same number of cells, as GitHub-flavoured Markdown requires [3], so a line that merely contains a pipe never triggers the insertion.

Only replies are separated. A root card<sup>G15</sup> has no inline padding<sup>G8</sup>, so render-markdown's virtual border already lines up there.

## 7. Interface changes

The only interface that changes is the Conversation section of the Diff summary<sup>G4</sup> + Conversation buffer. The capture in §4.1 shows it after this change. The capture below shows the same fixture comments drawn by the code before this change.

![The same comments drawn as ASCII boxes before this change](2026-11-30_conversation-comment-cards-assets/before-ascii-boxes.png)

> *Before: the underscore row above each top-level box draws as a horizontal rule, the table rows render as raw pipes inside the box, both replies render as code blocks because of their four-space indent (so `**Thanks.**` shows its asterisks), `vercel[bot]` shows as `vercelbot`, and the `[local · answered]` tag<sup>G22</sup> loses its brackets to link concealment.*

No `:AvaReview` command, option, key, or Command Palette entry changes. Comment display outside the conversation buffer keeps its existing look.

## 8. Decisions

- **Comment bodies stay as Markdown lines in the buffer, and the card<sup>G2</sup> is drawn by extmarks<sup>G6</sup> and the `statuscolumn`.** The rejected alternative was a better-behaved box in buffer text; any characters placed around Markdown in a Markdown buffer are parsed with it, which is the defect this change fixes. This would be revisited if the conversation stopped being a Markdown buffer, for example if a second frontend drew it.
- **The card's<sup>G2</sup> left edge (the rail<sup>G12</sup>) is drawn by a `statuscolumn` set only on the window showing the conversation buffer.** An inline virtual text<sup>G26</sup> rail at column 0 was tried first and rejected because it shows only on a line's first screen row<sup>G16</sup>, and `showbreak` is one value per window, so it cannot put a wrapped row's rail at the root indent for one line and the reply indent for another. A floating window per card was rejected because scrolling, cursor movement, and comment actions across dozens of floats are fragile. Evidence that would reverse it: inline virtual text that repeats on wrapped rows.
- **Long reply lines are split into shorter buffer lines that Markdown renders as one paragraph.** The rejected alternatives were leading spaces (a code block after four), `showbreak` or `breakindentopt=shift` (one value for the whole window), and `virt_text_win_col` padding (drawn over the text, hiding characters). The cost is that reply lines that cannot be split still wrap two cells left, and yanking a reply copies the split lines. Reverse when Neovim can indent a line's wrapped rows per line, for example `breakindent` counting inline virtual text<sup>G26</sup>.
- **Header tags<sup>G22</sup> are bracket-free buffer text.** Bracketed tags were rejected because render-markdown conceals the brackets of shortcut reference links<sup>G17</sup>, and end-of-line virtual text<sup>G26</sup> was rejected because Neovim clips it at the window edge. Reverse if the header moved out of the Markdown buffer.
- **The two highlight groups that colour the rail<sup>G12</sup> in the `statuscolumn` are recomputed from the card<sup>G2</sup> and rail colour groups each time jpr defines its highlights, overwriting any user setting.** Linking them like the other `AvaReview*` groups was rejected because a `statuscolumn` item takes one group, and no existing group has the rail's foreground on the card's background. Reverse if Neovim lets a `statuscolumn` item combine a foreground group with a background group.
- **Reply bodies get a blank line before a table that follows a text line.** Leaving the body untouched was rejected because render-markdown's top border would be a virtual line<sup>G25</sup>, which the reply's inline padding<sup>G8</sup> does not shift. Reverse if render-markdown's virtual lines start following inline padding.
- **Unclosed code fences and raw blocks<sup>G13</sup> are closed, in every comment body and in the PR description.** Leaving bodies as GitHub returned them was rejected because one open fence turns every later card<sup>G2</sup> into code; GitHub renders each comment separately, so the closer only restores what the author saw. Reverse if each comment is rendered as a Markdown document of its own, for example one float per comment, so a block can no longer cross into the next comment.
- **The conversation's window options (wrapping, the `statuscolumn`, no line numbers) are set only for the conversation buffer in the main window, after the buffer is shown there.** They are set with `scope = "local"`. Setting them on the window globally was rejected because the main window is reused for files and diffs, which would inherit a rail<sup>G12</sup> and lose their line numbers. Reverse if the conversation gets a window of its own that never shows another buffer.

## 9. Deliberately not handled

- Reply lines that cannot be split (wide table rows, code, headings, quotes, HTML, a single token longer than the width) still soft-wrap, and their wrapped rows start two cells left, under the root comment's<sup>G15</sup> text.
- render-markdown's other virtual lines<sup>G25</sup> inside a reply card<sup>G2</sup> are not shifted by the reply's padding: table rows wider than the window that render-markdown conceals and redraws (such as rows with long links), and tables with wrapped cells sized to the full window width, draw two cells left and may wrap their right border.
- Reflow<sup>G14</sup> measures raw buffer text, so a reply line holding a long link that render-markdown conceals to its label can end well short of the window edge.
- Top-level comments and the PR description are not reflowed<sup>G14</sup>, and comment display outside the conversation buffer keeps its old look.
- The rail's<sup>G12</sup> box-drawing characters assume `ambiwidth=single`.
- Link reference definitions some bots append, such as Vercel's `[vc]: #...`, are left in the body.

## 10. Open questions

1. `measure_text_width` uses the first window showing the buffer when the current window does not show it, and `vim.fn.win_findbuf` can return a window in another tab page. Should the width come from the review tab's main window instead, so a conversation also shown in another tab cannot set the reflow<sup>G14</sup> width?
2. The derived gutter<sup>G7</sup> groups are recomputed even when a user has set them, unlike the linked `AvaReview*` groups, which are defined with `default = true` and so yield to a user's definition. The branch does not record why the derived groups do not skip a group the user already set. Should they?

## 11. Sources

[1] Neovim, "Options: 'statuscolumn'", Neovim user documentation. https://neovim.io/doc/user/options.html#'statuscolumn'

[2] J. MacFarlane, "CommonMark Spec", version 0.31.2, 2024, sections 4.5 (Fenced code blocks), 4.6 (HTML blocks), 6.7 (Hard line breaks), and 6.8 (Soft line breaks). https://spec.commonmark.org/0.31.2/

[3] GitHub, "GitHub Flavored Markdown Spec", version 0.29-gfm, 2019, section 4.10 (Tables (extension)). https://github.github.com/gfm/#tables-extension-

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Build the engine<sup>G5</sup> from the branch so the plugin can start a review:

   ```sh
   cargo build --release -p ava-review
   ```

2. Load the plugin from this checkout instead of the released one, with render-markdown.nvim installed. With lazy.nvim, point the `AvandarLabs/ava-review.nvim` spec at the checkout with `dir = "<path to this checkout>"`, then restart Neovim inside the checkout.
3. Start a local-only review of the branch against `main` and open the conversation. Local notes stay on this machine, so nothing is posted to GitHub:

   ```vim
   :AvaReview local main
   :AvaReview conversation
   ```

   In a local review the conversation section is titled **Local Notes**.

4. Press `c` to open the compose window. A review started with an explicit base is not linked to a PR, so the window can save only a local note<sup>G11</sup> and its footer reads `local review (no linked PR)`. Paste this body and save with `<C-s>`:

   ```markdown
   Benchmarks on the new parser:
   | Case | Before | After |
   | --- | --- | --- |
   | small | 12 ms | 9 ms |
   ```

   - **Before this change:** the note was drawn in an ASCII box, its table rows showed raw pipes, and the `[local · unsent]` tag<sup>G22</sup> lost its brackets.
   - **Now:** the note is a card<sup>G2</sup> with a coloured rail<sup>G12</sup> on the left, a header line ending in `· local · unsent`, a bottom rule<sup>G1</sup>, and a bordered table.
5. With the cursor on that card<sup>G2</sup>, press `r` and save a reply of two or three long sentences.
   - **Before this change:** the reply was a box indented four spaces, which rendered as a code block.
   - **Now:** the reply is a card<sup>G2</sup> two cells right of the note, with a green rail<sup>G12</sup> and `↳` before the author, and no row of its text starts left of the reply's rail.
6. Run `:vertical resize 70`, then `:vertical resize 120`. The reply text breaks again at each width, and the cursor stays on the card<sup>G2</sup> it was on.
7. Run `:e README.md`, then press `<C-^>`. README shows no rail<sup>G12</sup> and keeps its own window options, such as line numbers if you use them; the conversation comes back with its cards<sup>G2</sup>.
8. Delete both local notes with `d` on each card<sup>G2</sup>.
9. Run the specs that cover the change, one at a time. Each prints `<name>: ok` when it passes:

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/comment_text_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/comment_cards_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/conversation_gutter_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/conversation_view_spec.lua
   ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Bottom rule (top rule) | The horizontal line drawn across a card<sup>G2</sup>: the top rule continues the header line to the right, and the bottom rule is drawn over the card's last, blank, line. Both are virtual text<sup>G26</sup>, not buffer text. |
| **G2** Card | How one comment looks in the conversation buffer: a coloured block with a left edge, a header line, the comment's Markdown, and a bottom line. Only the header and the comment text are real buffer text; Neovim draws the rest over the buffer. |
| **G3** Card part | Which part of a card<sup>G2</sup> a buffer line is: `top` (the header line), `inner` (any line between), or `bottom` (the last, blank, line). The rail's<sup>G12</sup> shape on each screen row<sup>G16</sup> depends on it. |
| **G4** Diff summary | The top of the conversation buffer: the PR's number and title, its branches, the changed-file counts, and the PR description. |
| **G5** Engine | The `ava-review serve` process that each review tab starts. The plugin asks it for the PR's comment threads<sup>G23</sup> and other review data. |
| **G6** Extmark | A Neovim mark attached to a position in a buffer that can colour a line or show extra text there without changing the buffer's text. Every part of a card<sup>G2</sup> except its text is drawn with extmarks. |
| **G7** Gutter | The five screen columns to the left of the text in the conversation window, filled by the window's `statuscolumn` option, which Neovim evaluates once for every screen row<sup>G16</sup>. jpr draws the rail<sup>G12</sup> there. |
| **G8** Inline padding | Two cells of virtual text<sup>G26</sup> placed at the start of each reply line, drawn in the reply card's<sup>G2</sup> colours. They push the reply's text, and the right end of its rail<sup>G12</sup>, two cells to the right without adding spaces to the buffer. |
| **G9** Layout | The data a pure builder returns for the conversation buffer: its lines, the colour spans, the extmarks<sup>G6</sup> to place, each line's card part<sup>G3</sup>, and each comment's first and last line. The view writes it into the buffer and keeps it for the next redraw. |
| **G10** Lazy continuation | A Markdown rule: a line that follows a list item or a block quote without a blank line can belong to that item or quote even though it lacks the item's indent or the quote's `>`. |
| **G11** Local thread (local note) | A comment thread<sup>G23</sup> that stays on the reviewer's machine instead of being posted to GitHub, which can be sent to a coding agent with `s`. Its header tags<sup>G22</sup> show how far it has got with the agent, such as `local · answered`. |
| **G12** Rail | A card's<sup>G2</sup> left edge: a vertical line with a rounded corner at the top and bottom, drawn in the gutter<sup>G7</sup>. A reply card's rail sits two cells further right and has its own colour. |
| **G13** Raw block (raw HTML block) | A Markdown block that starts with `<pre>`, `<textarea>`, `<script>`, or `<style>`. Markdown shows it as raw HTML up to a line holding `</pre>`, `</textarea>`, `</script>`, or `</style>`, even across blank lines. |
| **G14** Reflow | Splitting a long reply line at spaces into several shorter buffer lines that fit beside the reply's rail<sup>G12</sup>. The code is `reflow_markdown_lines`. Top-level comments are not reflowed. |
| **G15** Root comment (root card) | The first comment of a thread<sup>G23</sup>, drawn at the left with no extra indent. In a local thread<sup>G11</sup>, the replies under it are drawn as cards<sup>G2</sup> two cells further right. |
| **G16** Screen row (wrapped row) | One row of the window as drawn. A buffer line longer than the window takes several screen rows, and the second and later ones are its wrapped rows. |
| **G17** Shortcut reference link | Markdown link syntax written as just `[text]`. render-markdown.nvim hides its brackets, so a tag<sup>G22</sup> written `[draft]` showed as `draft` and `vercel[bot]` as `vercelbot`. |
| **G18** Soft line break | A line break inside a Markdown paragraph, which renders as a space. Reflow<sup>G14</sup> relies on it: the split lines still render as one paragraph. |
| **G19** Status note | A line on a card<sup>G2</sup> above the comment text: either the error GitHub returned for the comment's last send, or a prompt to press `e` to recover text written offline that a concurrent edit on GitHub replaced. The code calls it a note. |
| **G20** Sync error | The error GitHub returned the last time jpr tried to send a comment, shown as a status note<sup>G19</sup> on the comment's card<sup>G2</sup>. |
| **G21** Sync state | Where an unpublished comment is on its way to GitHub: `draft`, `queued`, `sending`, or `failed`. The card<sup>G2</sup> header shows it as a tag<sup>G22</sup>. |
| **G22** Tag (badge) | A short label after the author and time in a card<sup>G2</sup> header, such as `draft` or `local · answered`. Cards show tags as plain text after a ` · `, while other views show the bracketed form, called a badge. |
| **G23** Thread | What the engine<sup>G5</sup> returns for each conversation entry: a first comment and any replies under it. The conversation buffer draws one card<sup>G2</sup> per comment in it. |
| **G24** Thread popup | The floating window that `gt` opens over a commented line in a diff, listing that thread's<sup>G23</sup> comments. This change does not alter it. |
| **G25** Virtual line | A screen row<sup>G16</sup> that Neovim draws between buffer lines but that belongs to no buffer line. render-markdown.nvim draws a table's top border as one when the table follows a line of text. |
| **G26** Virtual text | Text an extmark<sup>G6</sup> draws on the screen that is not in the buffer, so Markdown never parses it. It can sit inline, pushing the line's text right; at the end of a line, where the window edge clips it; or over the text. |

</small>
