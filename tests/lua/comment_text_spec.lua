local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local comment_text = require("jpr.render.comment_text")
local threads = require("jpr.render.threads")

local function render_body(body)
    return comment_text.render_body(body)
end

assert(render_body("Overall looks clean!") == "Overall looks clean!", render_body("Overall looks clean!"))
assert(render_body("a < b and <https://example.com>") == "a < b and <https://example.com>", render_body("a < b and <https://example.com>"))
assert(render_body("rock &amp; roll") == "rock & roll", render_body("rock &amp; roll"))

local docs_link = '<a href="https://example.com/docs">the docs</a>'
assert(render_body(docs_link) == "[the docs](https://example.com/docs)", render_body(docs_link))

local avatar = '<a href="https://vercel.com/avandar-labs/avandar"><sup><img src="https://vercel.com/api/www/avatar?projectId=prj&teamId=team&s=32" width="16" height="16" align="middle" alt="" /></sup></a>'
assert(
    render_body(avatar) == "[image: avatar](https://vercel.com/avandar-labs/avandar)",
    render_body(avatar)
)

local clock = '<relative-time datetime="2026-11-23T19:55:08.198Z">Nov 23, 2026 7:55pm UTC</relative-time>'
assert(render_body(clock) == "Nov 23, 2026 7:55pm UTC", render_body(clock))

local picture = '<a href="https://vercel.com/vercel-agent/request-review?owner=AvandarLabs&repo=avandar&pr=330" rel="noreferrer"><picture><source media="(prefers-color-scheme: dark)" srcset="https://agents-vade-review.vercel.sh/request-review-dark.svg"><source media="(prefers-color-scheme: light)" srcset="https://agents-vade-review.vercel.sh/request-review-light.svg"><img src="https://agents-vade-review.vercel.sh/request-review-light.svg" alt="Request Review"></picture></a>'
assert(
    render_body(picture) == "[Request Review](https://vercel.com/vercel-agent/request-review?owner=AvandarLabs&repo=avandar&pr=330)",
    render_body(picture)
)

local rule = "above\n\n<hr/>\n\nbelow"
local rendered_rule = render_body(rule)
assert(rendered_rule:find("<hr", 1, true) == nil, rendered_rule)
assert(rendered_rule:find("---", 1, true) ~= nil, rendered_rule)
assert(rendered_rule:find("above", 1, true) ~= nil and rendered_rule:find("below", 1, true) ~= nil, rendered_rule)

local banner = '<!-- react-doctor:summary -->\n<a href="https://react.doctor"><img src="https://raw.githubusercontent.com/millionco/react-doctor/main/packages/website/public/react-doctor-og-banner.svg" alt="React Doctor" width="244" /></a>'
local rendered_banner = render_body(banner)
assert(rendered_banner:find("[React Doctor](https://react.doctor)", 1, true) ~= nil, rendered_banner)
assert(rendered_banner:find("<", 1, true) == nil, rendered_banner)
assert(rendered_banner:find("react-doctor:summary", 1, true) == nil, rendered_banner)

assert(render_body("![Ready](https://vercel.com/static/status/ready.svg)") == "*[Ready]*", render_body("![Ready](https://vercel.com/static/status/ready.svg)"))
assert(render_body("![](https://example.com/files/shot.png)") == "*[image: shot.png]*", render_body("![](https://example.com/files/shot.png)"))

local fenced = "see\n```html\n<img src=\"x\" alt=\"nope\">\n```\n"
local rendered_fence = render_body(fenced)
assert(rendered_fence:find('<img src="x" alt="nope">', 1, true) ~= nil, rendered_fence)
assert(render_body("use `<img alt=\"x\">` here") == "use `<img alt=\"x\">` here", render_body("use `<img alt=\"x\">` here"))

-- Link reference definitions no link in the body uses are hidden (GitHub never
-- shows them); referenced ones stay so render-markdown can resolve the link.
local vercel_def = "[vc]: #FkEctZ2B8oAOoLAA7XWEDfavqi4kEPmNp0fwCfaG3/M=:eyJpc01vbm9yZXBvIjp0cnVlLCJ0eXBlIjoiZ2l0aHViIn0="
local vercel = render_body(vercel_def .. "\n**The latest updates on your projects**. Learn more.")
assert(vercel == "**The latest updates on your projects**. Learn more.", vercel)
local supabase = render_body("[supa]:frbelerytsmadmmdwgcl\n\nUpdates to Preview Branch")
assert(supabase == "Updates to Preview Branch", supabase)
local around = render_body("before\n\n[vc]: #abc:def\n\nafter")
assert(around == "before\n\nafter", around)
for _, kept_body in ipairs({
    "see [docs][d]\n\n[d]: https://x",
    "see [docs][]\n\n[docs]: https://x",
    "see [docs]\n\n[docs]: https://x",
    "see [the  Docs][D]\n\n[the docs]: https://x 'Title'",
    "see [docs][d]\n\n  [d]: <https://x>",
    "```\n\n[d]: https://x\n```",
    "~~~md\n\n[d]: https://x\n~~~",
    "a paragraph line\n[d]: https://x",
    "[d]: https://x \"unclosed title",
    "text\n\n    [d]: https://x",
}) do
    assert(render_body(kept_body) == kept_body, "kept: " .. render_body(kept_body))
end
local mixed = render_body("[vc]: #abc\n[d]: https://x\n[e]: https://y\n\nsee [docs][d]")
assert(mixed == "[d]: https://x\n\nsee [docs][d]", mixed)
local remaining_lines = comment_text.strip_unused_link_definitions({ "[a]: x", "", "text" })
assert(vim.deep_equal(remaining_lines, { "", "text" }), vim.inspect(remaining_lines))
local supabase_paragraph = render_body("[supa]:frbelerytsmadmmdwgcl\nUpdates to Preview Branch")
assert(supabase_paragraph == "Updates to Preview Branch", supabase_paragraph)
local function assert_definitions_kept(lines, reason)
    local stripped = comment_text.strip_unused_link_definitions(lines)
    assert(vim.deep_equal(stripped, lines), reason .. ": " .. vim.inspect(stripped))
end
for _, tag in ipairs({ "pre", "script", "style", "textarea" }) do
    assert_definitions_kept({ "<" .. tag .. ">", "", "[d]: https://x", "</" .. tag .. ">" }, "a raw " .. tag .. " block")
end
assert_definitions_kept({ "- ```", "", "  [d]: x", "  ```" }, "a fence opened on a list item line")
assert_definitions_kept({ "1. ~~~md", "", "   [d]: x", "   ~~~" }, "a fence opened on an ordered list item line")
assert_definitions_kept({ "[d]: foo(bar" }, "a bare destination with an unbalanced parenthesis")
assert_definitions_kept({ "[d]: https://x", '"title"' }, "a definition whose title is on the next line")
assert_definitions_kept({ "[d]: https://x", "'multi", "line title'" }, "a definition whose title starts on the next line")
local balanced_destination = comment_text.strip_unused_link_definitions({ "[d]: foo(bar)", "", "text" })
assert(vim.deep_equal(balanced_destination, { "", "text" }), vim.inspect(balanced_destination))
local after_heading = comment_text.strip_unused_link_definitions({ "# Title", "[vc]: #abc", "text" })
assert(vim.deep_equal(after_heading, { "# Title", "text" }), vim.inspect(after_heading))
local after_comment = comment_text.strip_unused_link_definitions({ "<!-- bot:summary -->", "[vc]: #abc", "text" })
assert(vim.deep_equal(after_comment, { "<!-- bot:summary -->", "text" }), vim.inspect(after_comment))
local three_spaces = render_body("   [vc]: #abc\n\ntext")
assert(three_spaces == "text", three_spaces)
local after_list_fence = comment_text.strip_unused_link_definitions({ "- ```", "  code", "  ```", "", "[vc]: #abc" })
assert(vim.deep_equal(after_list_fence, { "- ```", "  code", "  ```", "" }), vim.inspect(after_list_fence))
local open_comment = render_body("<!--\n\n[d]: x-->\nvisible text")
assert(open_comment == "visible text", open_comment)
assert_definitions_kept({ "<!-- bot", "", "[vc]: #abc", "-->" }, "a multi-line HTML comment")
assert_definitions_kept({ "[d]: x-->" }, "a definition line holding a comment closer")
assert_definitions_kept({ "text", "    <!-- c -->", "[d]: x" }, "an indented comment line continues the paragraph")
assert_definitions_kept({ "[foo\\]: bar" }, "a label ending in an escaped bracket")
local even_backslashes = comment_text.strip_unused_link_definitions({ "[foo\\\\]: bar", "", "text" })
assert(vim.deep_equal(even_backslashes, { "", "text" }), vim.inspect(even_backslashes))
assert_definitions_kept({ "[d]: x", "  indented" }, "a definition followed by an indented line")
assert_definitions_kept({ "- item", "", "  [vc]: #x", "continued" }, "an indented definition followed by a lazy continuation")
local indented_before_blank = comment_text.strip_unused_link_definitions({ "- item", "", "  [vc]: #x", "" })
assert(vim.deep_equal(indented_before_blank, { "- item", "", "" }), vim.inspect(indented_before_blank))
assert_definitions_kept({ "[café]: x" }, "a label with non-ASCII bytes")
assert_definitions_kept({ "$$", "", "[d]: x", "$$" }, "a display math block")
for _, using_text in ipairs({
    "use `<!--` and see [docs][d]",
    "see [docs][d] <!-- note",
    "<!--\nhidden\n--> see [docs][d]",
    "$$ price\nsee [docs][d]",
    "$$\nx\n$$ see [docs][d]",
}) do
    local using_lines = vim.split("[d]: https://x\n\n" .. using_text, "\n", { plain = true })
    assert_definitions_kept(using_lines, "a link on a comment or math line still uses its definition")
end
local after_math = comment_text.strip_unused_link_definitions({ "$$", "x", "$$", "", "[vc]: #abc" })
assert(vim.deep_equal(after_math, { "$$", "x", "$$", "" }), vim.inspect(after_math))

-- close_unterminated_blocks: a body's open code fence or raw HTML block is
-- closed so it cannot swallow the Markdown of the next card.
local unclosed = comment_text.close_unterminated_blocks({ "see", "```lua", "local x = 1" })
assert(vim.deep_equal(unclosed, { "see", "```lua", "local x = 1", "```" }), vim.inspect(unclosed))
local balanced = { "```", "code", "```", "after" }
assert(vim.deep_equal(comment_text.close_unterminated_blocks(balanced), balanced), "closed fences stay as they are")
local long_opener = comment_text.close_unterminated_blocks({ "~~~~", "~~~", "still code" })
assert(vim.deep_equal(long_opener, { "~~~~", "~~~", "still code", "~~~~" }), vim.inspect(long_opener))
local tick_info = { "``` not a fence ` here", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_blocks(tick_info), tick_info), "a backtick in the info string means no fence")
local indented_code = { "    ```", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_blocks(indented_code), indented_code), "four spaces of indent is code, not a fence")
local closer_with_text = comment_text.close_unterminated_blocks({ "```", "``` not a closer" })
assert(vim.deep_equal(closer_with_text, { "```", "``` not a closer", "```" }), vim.inspect(closer_with_text))
local list_fence = comment_text.close_unterminated_blocks({ "- item", "  ```lua", "  code" })
assert(vim.deep_equal(list_fence, { "- item", "  ```lua", "  code", "  ```" }), "the closer keeps the opener's indent: " .. vim.inspect(list_fence))
local original = { "```" }
comment_text.close_unterminated_blocks(original)
assert(#original == 1, "the input list is not mutated")
local unclosed_pre = comment_text.close_unterminated_blocks({ "see", "<pre>", "raw text" })
assert(vim.deep_equal(unclosed_pre, { "see", "<pre>", "raw text", "</pre>" }), vim.inspect(unclosed_pre))
local unclosed_script = comment_text.close_unterminated_blocks({ "<SCRIPT type=x>", "let x = 1" })
assert(vim.deep_equal(unclosed_script, { "<SCRIPT type=x>", "let x = 1", "</script>" }), vim.inspect(unclosed_script))
for _, closed_raw in ipairs({ { "<pre>one line</pre>", "after" }, { "<style>", "a {}", "</STYLE>", "after" } }) do
    assert(vim.deep_equal(comment_text.close_unterminated_blocks(closed_raw), closed_raw), "closed raw blocks stay: " .. vim.inspect(closed_raw))
end
local list_pre = comment_text.close_unterminated_blocks({ "- item", "   <pre>", "   raw text" })
assert(
    vim.deep_equal(list_pre, { "- item", "   <pre>", "   raw text", "   </pre>" }),
    "a raw opener indented 1 to 3 spaces is closed with its indent, inside its list item: " .. vim.inspect(list_pre)
)
local indented_raw = { "    <pre>", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_blocks(indented_raw), indented_raw), "four spaces of indent is code, not a raw block")
local dashed_tag = { "<pre-x>", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_blocks(dashed_tag), dashed_tag), "<pre-x> does not open a raw block")
local prefix_closer = comment_text.close_unterminated_blocks({ "<PRE class=x>", "</prefix>", "text" })
assert(vim.deep_equal(prefix_closer, { "<PRE class=x>", "</prefix>", "text", "</pre>" }), "</prefix> does not close <pre>: " .. vim.inspect(prefix_closer))
local other_closer = { "<pre>", "x", "</style>", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_blocks(other_closer), other_closer), "any raw closing tag ends a raw block")
local fence_in_pre = comment_text.close_unterminated_blocks({ "<textarea>", "```", "text" })
assert(vim.deep_equal(fence_in_pre, { "<textarea>", "```", "text", "</textarea>" }), "a fence inside a raw block is text: " .. vim.inspect(fence_in_pre))
local pre_in_fence = comment_text.close_unterminated_blocks({ "```", "<pre>", "code" })
assert(vim.deep_equal(pre_in_fence, { "```", "<pre>", "code", "```" }), "a raw tag inside a fence is code: " .. vim.inspect(pre_in_fence))

-- separate_tables: a table header row right after a non-blank line gets a
-- blank line before it (same GFM meaning), so render-markdown's top border
-- overwrites a real line instead of drawing a virtual one.
local separate = comment_text.separate_tables
local intro_table = { "Intro text", "| a | b |", "| - | - |", "| 1 | 2 |" }
assert(
    vim.deep_equal(separate(intro_table), { "Intro text", "", "| a | b |", "| - | - |", "| 1 | 2 |" }),
    vim.inspect(separate(intro_table))
)
local second_table = { "| a |", "| - |", "", "text", "b | c", ":--- | ---:" }
assert(
    vim.deep_equal(separate(second_table), { "| a |", "| - |", "", "text", "", "b | c", ":--- | ---:" }),
    "a later table after a paragraph is separated too: " .. vim.inspect(separate(second_table))
)
assert(vim.deep_equal(separate({ "# Title", "| a |", "| - |" }), { "# Title", "", "| a |", "| - |" }), "a table right after a heading gets a blank line before it")
for _, unchanged in ipairs({
    { "Intro", "", "| a | b |", "| - | - |" },
    { "| a | b |", "| - | - |", "| c | d |", "| - | - |" },
    { "```", "text", "| a | b |", "| - | - |", "```" },
    { "<pre>", "text", "| a | b |", "| - | - |", "</pre>" },
    { "- item", "| a | b |", "| - | - |" },
    { "> quote", "| a | b |", "| - | - |" },
    { "text", "a | b | c", "- | -" },
    { "text", "a | b", "- | -" },
    { "text", "| a |", "    | - |" },
    { "text", "| a |", " \t| - |" },
    { "text", "a | b", "c | d" },
    { "text", "a \\| b", "--- | ---" },
    { "<div>", "| a | b |", "| - | - |" },
    { "text", "<details>", "| a |", "| - |" },
}) do
    assert(vim.deep_equal(separate(unchanged), unchanged), "kept as is: " .. vim.inspect(separate(unchanged)))
end
local separate_input = { "Intro", "| a |", "| - |" }
separate(separate_input)
assert(#separate_input == 3, "the input list is not mutated")

-- reflow_markdown_lines: long paragraph and list item lines become soft line
-- breaks that fit the width; everything else is kept as it is.
local reflow = comment_text.reflow_markdown_lines
local twelve_words = "one two three four five six seven eight nine ten eleven twelve"
assert(
    vim.deep_equal(reflow({ twelve_words }, 22), { "one two three four", "five six seven eight", "nine ten eleven twelve" }),
    vim.inspect(reflow({ twelve_words }, 22))
)
assert(
    vim.deep_equal(reflow({ "- alpha beta gamma delta epsilon zeta eta theta" }, 20), { "- alpha beta gamma", "delta epsilon zeta", "eta theta" }),
    "list items continue as lazy continuation lines"
)
assert(
    vim.deep_equal(reflow({ "- supercalifragilisticexpialidocious word" }, 20), { "- supercalifragilisticexpialidocious", "word" }),
    "a list marker never ends a line alone"
)
assert(
    vim.deep_equal(reflow({ "aaaa bbbb cccc dddd - eeee # ffff > gggg 1. hhhh" }, 20), { "aaaa bbbb cccc dddd -", "eeee # ffff > gggg 1.", "hhhh" }),
    "never breaks before a word that could start a block"
)
assert(
    vim.deep_equal(reflow({ "run `cmd with many words inside` please now" }, 20), { "run `cmd with many words inside`", "please now" }),
    "never breaks inside an inline code span"
)
assert(
    vim.deep_equal(reflow({ "alpha beta gamma delta epsilon zeta  " }, 20), { "alpha beta gamma", "delta epsilon zeta  " }),
    "a trailing hard line break stays on the last piece"
)
assert(
    vim.deep_equal(reflow({ "alpha  beta gamma delta epsilon zeta" }, 20), { "alpha  beta gamma", "delta epsilon zeta" }),
    "spacing inside a piece is kept"
)
local kept_lines = {
    "| a long table row | with many cells | that is wide |",
    "",
    "$$ a long display math line that keeps going and going $$",
    "- - - - - - - - - - - - - - - -",
    "# a long heading line that keeps going and going",
    "> a long quote line that keeps going and going",
    "    an indented code line that keeps going and going",
    "<details> an html line that keeps going and going",
    "[vc]: #a-long-reference-definition that keeps going",
    "```",
    "code inside a fence that keeps going and going on",
    "```",
    "short line",
}
assert(vim.deep_equal(reflow(kept_lines, 20), kept_lines), vim.inspect(reflow(kept_lines, 20)))
assert(vim.deep_equal(reflow({ twelve_words }, 10), { twelve_words }), "widths under 20 do not reflow")
assert(vim.deep_equal(reflow({ twelve_words }, nil), { twelve_words }), "no width, no reflow")
local long_url = "see https://example.com/a/very/long/path/that/never/fits/anywhere ok"
assert(
    vim.deep_equal(reflow({ long_url }, 20), { "see https://example.com/a/very/long/path/that/never/fits/anywhere", "ok" }),
    "a word longer than the width stays whole"
)
assert(
    vim.deep_equal(reflow({ "alpha beta gamma (delta epsilon)" }, 20), { "alpha beta gamma", "(delta epsilon)" }),
    "a word starting with ( can start a continuation line"
)
local reflowed_words = reflow({ twelve_words }, 20)
local function assert_block_kept(block_lines, message)
    local input = vim.list_extend(vim.list_extend({}, block_lines), { twelve_words })
    local expected = vim.list_extend(vim.list_extend({}, block_lines), reflowed_words)
    assert(
        vim.deep_equal(reflow(input, 20), expected),
        message .. " is kept whole and the next paragraph reflows: " .. vim.inspect(reflow(input, 20))
    )
end
assert_block_kept({
    "| a | b |",
    "| - | - |",
    "| 1 | 2 |",
    "a long lazy table row without pipes that keeps going",
    "",
}, "a table and its lazy rows up to a blank line")
assert_block_kept({ "<pre>", "a long line inside pre that keeps going and going", "</pre>" }, "lines inside a pre block")
assert_block_kept({ "<textarea>", "a long line inside a textarea that keeps going", "</textarea>" }, "lines inside a textarea block")
assert_block_kept({ "<SCRIPT type=x>", "a long line inside a script that keeps going", "</script>" }, "lines inside a script block")
assert_block_kept({ "<style>", "a long line inside a style that keeps going and going", "</style>" }, "lines inside a style block")
assert_block_kept({ "<pre>one line</pre>" }, "a raw block that closes on its own line")
assert_block_kept({ "$$", "a long line inside display math that keeps going", "$$" }, "lines inside a display math block")
assert(
    vim.deep_equal(reflow({ "<pre-x>", twelve_words }, 20), vim.list_extend({ "<pre-x>" }, reflowed_words)),
    "<pre-x> opens no kept block: " .. vim.inspect(reflow({ "<pre-x>", twelve_words }, 20))
)
assert_block_kept({ "<pre>", "</prefix>", "a long line inside pre after a prefix tag", "</PRE>" }, "a pre block that </prefix> does not close")
assert(
    vim.deep_equal(reflow({ "<pre>", "x", "</style>", twelve_words }, 20), vim.list_extend({ "<pre>", "x", "</style>" }, reflowed_words)),
    "a raw block ends at any raw closing tag: " .. vim.inspect(reflow({ "<pre>", "x", "</style>", twelve_words }, 20))
)
assert_block_kept({ "- item", "   <pre>", "a long line inside an indented pre that keeps going", "</pre>" }, "lines inside an indented pre block")
assert(
    vim.deep_equal(reflow({ "aaaa bbbb cccc C:\\ dddd eeee" }, 20), { "aaaa bbbb cccc C:\\ dddd", "eeee" }),
    "never breaks right after a backslash: " .. vim.inspect(reflow({ "aaaa bbbb cccc C:\\ dddd eeee" }, 20))
)
for _, task_line in ipairs({ "- [ ] supercalifragilisticexpialidocious word", "* [x] supercalifragilisticexpialidocious word" }) do
    local expected = { task_line:sub(1, -6), "word" }
    assert(vim.deep_equal(reflow({ task_line }, 20), expected), "a task checkbox never ends a line alone: " .. vim.inspect(reflow({ task_line }, 20)))
end
assert(
    vim.deep_equal(reflow({ "1. [ ] supercalifragilisticexpialidocious word" }, 20), { "1. [ ] supercalifragilisticexpialidocious", "word" }),
    "an ordered task checkbox never ends a line alone: " .. vim.inspect(reflow({ "1. [ ] supercalifragilisticexpialidocious word" }, 20))
)
local cjk_line = "日本語の文章 です ここに 長い 文章が あります とても 長い"
assert(
    vim.deep_equal(reflow({ cjk_line }, 20), { "日本語の文章 です", "ここに 長い 文章が", "あります とても 長い" }),
    "wide characters are measured in display cells: " .. vim.inspect(reflow({ cjk_line }, 20))
)
assert_block_kept({ "| a | b |", "```", "a long line inside a fence right after a table row", "```" }, "a fence right after a table row")
assert_block_kept({ "| a | b |", "<pre>", "", "a long line inside pre right after a table row", "</pre>" }, "a pre block right after a table row")
assert_block_kept({ "| a | b |", "$$", "", "a long line inside math right after a table row", "$$" }, "a math block right after a table row")
local reflow_input = { twelve_words }
reflow(reflow_input, 20)
assert(#reflow_input == 1 and reflow_input[1] == twelve_words, "the input list is not mutated")
local plain = threads.create_message_layout()
threads.append_formatted_message(plain, { threadId = "T" }, {
    id = "M",
    author = "bot",
    created = "c",
    updated = "c",
    body = '<a href="https://example.com">docs</a>',
})
assert(table.concat(plain.lines, "\n"):find("[docs](https://example.com)", 1, true) ~= nil, table.concat(plain.lines, "\n"))

local virt = threads.create_expanded_virt_lines_from_threads({
    {
        messages = {
            { author = "bot", body = '<a href="https://react.doctor">React Doctor</a>' },
        },
    },
}, false)
local virt_text = table.concat(vim.tbl_map(function(row)
    return row[1][1]
end, virt), "\n")
assert(virt_text:find("[React Doctor](https://react.doctor)", 1, true) ~= nil, virt_text)
assert(virt_text:find("<a ", 1, true) == nil, virt_text)

print("comment_text_spec: ok")
