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

-- close_unterminated_fence: a body's open code fence is closed so it cannot
-- swallow the Markdown of the next card.
local unclosed = comment_text.close_unterminated_fence({ "see", "```lua", "local x = 1" })
assert(vim.deep_equal(unclosed, { "see", "```lua", "local x = 1", "```" }), vim.inspect(unclosed))
local balanced = { "```", "code", "```", "after" }
assert(vim.deep_equal(comment_text.close_unterminated_fence(balanced), balanced), "closed fences stay as they are")
local long_opener = comment_text.close_unterminated_fence({ "~~~~", "~~~", "still code" })
assert(vim.deep_equal(long_opener, { "~~~~", "~~~", "still code", "~~~~" }), vim.inspect(long_opener))
local tick_info = { "``` not a fence ` here", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_fence(tick_info), tick_info), "a backtick in the info string means no fence")
local indented_code = { "    ```", "text" }
assert(vim.deep_equal(comment_text.close_unterminated_fence(indented_code), indented_code), "four spaces of indent is code, not a fence")
local closer_with_text = comment_text.close_unterminated_fence({ "```", "``` not a closer" })
assert(vim.deep_equal(closer_with_text, { "```", "``` not a closer", "```" }), vim.inspect(closer_with_text))
local list_fence = comment_text.close_unterminated_fence({ "- item", "  ```lua", "  code" })
assert(vim.deep_equal(list_fence, { "- item", "  ```lua", "  code", "  ```" }), "the closer keeps the opener's indent: " .. vim.inspect(list_fence))
local original = { "```" }
comment_text.close_unterminated_fence(original)
assert(#original == 1, "the input list is not mutated")

-- reflow_markdown_lines: long paragraph and list item lines become soft line
-- breaks that fit the width; everything else is kept as it is.
local function reflow(lines, width)
    return comment_text.reflow_markdown_lines(lines, width)
end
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
    assert(vim.deep_equal(reflow(input, 20), expected), message .. ": " .. vim.inspect(reflow(input, 20)))
end
assert_block_kept({
    "| a | b |",
    "| - | - |",
    "| 1 | 2 |",
    "a long lazy table row without pipes that keeps going",
    "",
}, "a table continues until a blank line")
assert_block_kept({ "<pre>", "a long line inside pre that keeps going and going", "</pre>" }, "pre block")
assert_block_kept({ "<textarea>", "a long line inside a textarea that keeps going", "</textarea>" }, "textarea block")
assert_block_kept({ "<SCRIPT type=x>", "a long line inside a script that keeps going", "</script>" }, "script block")
assert_block_kept({ "<style>", "a long line inside a style that keeps going and going", "</style>" }, "style block")
assert_block_kept({ "<pre>one line</pre>" }, "a raw block can close on its own line")
assert_block_kept({ "$$", "a long line inside display math that keeps going", "$$" }, "display math block")
assert(
    vim.deep_equal(reflow({ "aaaa bbbb cccc C:\\ dddd eeee" }, 20), { "aaaa bbbb cccc C:\\ dddd", "eeee" }),
    "never breaks right after a backslash: " .. vim.inspect(reflow({ "aaaa bbbb cccc C:\\ dddd eeee" }, 20))
)
for _, task_line in ipairs({ "- [ ] supercalifragilisticexpialidocious word", "* [x] supercalifragilisticexpialidocious word" }) do
    local expected = { task_line:sub(1, -6), "word" }
    assert(vim.deep_equal(reflow({ task_line }, 20), expected), "a task checkbox never ends a line alone: " .. vim.inspect(reflow({ task_line }, 20)))
end
local reflow_input = { twelve_words }
reflow(reflow_input, 20)
assert(#reflow_input == 1 and reflow_input[1] == twelve_words, "the input list is not mutated")
local layout = threads.create_message_layout()
threads.append_formatted_message(layout, { threadId = "T" }, {
    id = "M1",
    author = "alice",
    created = "2026-11-20T00:00:00Z",
    updated = "2026-11-20T00:00:00Z",
    body = '<a href="https://react.doctor">React Doctor</a> found issues.',
}, { box = true, width = 48, indent = 0 })
threads.append_formatted_message(layout, { threadId = "T" }, {
    id = "M2",
    author = "bob",
    created = "2026-11-20T01:00:00Z",
    updated = "2026-11-20T01:00:00Z",
    body = "Agreed.",
}, { box = true, width = 48, indent = 4 })

local boxed = table.concat(layout.lines, "\n")
assert(boxed:find("[React Doctor](https://react.doctor)", 1, true) ~= nil, boxed)
assert(boxed:find("<a ", 1, true) == nil, boxed)
assert(boxed:find("_", 1, true) ~= nil and boxed:find("|", 1, true) ~= nil, boxed)
local saw_reply = false
for _, line in ipairs(layout.lines) do
    assert(vim.fn.strdisplaywidth(line) <= 48, line .. " width " .. vim.fn.strdisplaywidth(line))
    if line:find("@alice", 1, true) then
        assert(line:sub(1, 1) == "|", "root comment box is not indented: " .. line)
    end
    if line:find("@bob", 1, true) then
        assert(line:sub(1, 4) == "    ", "reply box is indented: " .. line)
        saw_reply = true
    end
end
assert(saw_reply, boxed)
assert(layout.message_ranges[1].last >= layout.message_ranges[1].first + 2, vim.inspect(layout.message_ranges[1]))
assert(layout.message_ranges[2].first > layout.message_ranges[1].last, vim.inspect(layout.message_ranges))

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
