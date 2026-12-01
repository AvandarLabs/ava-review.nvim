-- Pure rendering of GitHub comment bodies: HTML and Markdown images become
-- readable text, a body's unclosed code fence or raw HTML block can be closed
-- so it never swallows the Markdown after it, and long lines can be reflowed
-- into soft line breaks.

local M = {}

local NAMED_ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " " }
local VOID_TAGS = { img = true, source = true, br = true, hr = true }
local BLOCK_TAGS = {
    p = true,
    div = true,
    tr = true,
    li = true,
    summary = true,
    h1 = true,
    h2 = true,
    h3 = true,
    h4 = true,
    h5 = true,
    h6 = true,
    blockquote = true,
    figcaption = true,
    section = true,
    article = true,
    header = true,
    footer = true,
    table = true,
    thead = true,
    tbody = true,
    ul = true,
    ol = true,
    details = true,
    figure = true,
    center = true,
}

local function code_point_to_char(code, fallback)
    if not code or code < 0 or code > 0x10FFFF then
        return fallback
    end
    local ok, character = pcall(utf8.char, code)
    return ok and character or fallback
end

--- Decodes the named and numeric entities GitHub leaves in comment text.
function M.decode_entities(text)
    local decoded = tostring(text or ""):gsub("&#x(%x+);", function(hex)
        return code_point_to_char(tonumber(hex, 16), "&#x" .. hex .. ";")
    end)
    decoded = decoded:gsub("&#(%d+);", function(digits)
        return code_point_to_char(tonumber(digits), "&#" .. digits .. ";")
    end)
    return (decoded:gsub("&(%a+);", function(name)
        return NAMED_ENTITIES[name] or ("&" .. name .. ";")
    end))
end

local function read_attribute_value(source, index)
    local quote = source:sub(index, index)
    if quote == '"' or quote == "'" then
        local close_at = source:find(quote, index + 1, true)
        if not close_at then
            return source:sub(index + 1), #source + 1
        end
        return source:sub(index + 1, close_at - 1), close_at + 1
    end
    local value = source:match("^[^%s/]+", index) or ""
    return value, index + #value
end

local function attribute_value(attrs, wanted)
    local index = 1
    local source = attrs or ""
    while index <= #source do
        local start_name, end_name, name = source:find("([%a_:][%w%-%.:]*)", index)
        if not start_name then
            return nil
        end
        index = end_name + 1
        local separator = source:match("^%s*=%s*", index)
        if not separator then
            if name:lower() == wanted then
                return ""
            end
        else
            index = index + #separator
            local value, next_index = read_attribute_value(source, index)
            if name:lower() == wanted then
                return M.decode_entities(value)
            end
            index = next_index
        end
    end
    return nil
end

local function clean_label(text)
    return (tostring(text or ""):gsub("[%[%]\r\n]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function filename_from_url(url)
    local path = tostring(url or ""):gsub("%?.*", ""):gsub("#.*", "")
    local name = path:match("([^/]+)$") or ""
    if name == "" or name == "." then
        return ""
    end
    return name
end

local function image_placeholder(attrs)
    local alt = attribute_value(attrs, "alt")
    if alt and alt ~= "" then
        return "*[" .. clean_label(alt) .. "]*"
    end
    local filename = filename_from_url(attribute_value(attrs, "src") or "")
    if filename == "" then
        return "*[image]*"
    end
    return "*[image: " .. filename .. "]*"
end

local function render_anchor(attrs, inner)
    local href = attribute_value(attrs, "href") or ""
    local compact = vim.trim(tostring(inner or "")):gsub("%s+", " ")
    local image_label = compact:match("^%*%[(.*)%]%*$")
    local text = image_label and clean_label(image_label) or clean_label(inner)
    if href == "" then
        return text
    end
    if text == "" then
        text = href
    end
    return "[" .. text .. "](" .. href:gsub("[%s\r\n]", "") .. ")"
end

local function wrap_marker(inner, marker)
    if vim.trim(inner) == "" then
        return ""
    end
    return marker .. inner .. marker
end

local function render_code(inner)
    if inner:find("\n", 1, true) or inner:find("`", 1, true) then
        return inner
    end
    return "`" .. inner .. "`"
end

local function render_void(name, attrs)
    if name == "img" then
        return image_placeholder(attrs)
    end
    if name == "br" then
        return "\n"
    end
    if name == "hr" then
        return "\n---\n"
    end
    return ""
end

local function render_media(name, inner)
    local label = vim.trim(inner)
    if label ~= "" then
        return label
    end
    return "*[" .. name .. "]*"
end

local function render_paired(name, attrs, inner)
    if name == "a" then
        return render_anchor(attrs, inner)
    end
    if name == "strong" or name == "b" then
        return wrap_marker(inner, "**")
    end
    if name == "em" or name == "i" then
        return wrap_marker(inner, "*")
    end
    if name == "code" or name == "kbd" then
        return render_code(inner)
    end
    if name == "pre" then
        return "\n" .. inner .. "\n"
    end
    if name == "del" or name == "s" then
        return wrap_marker(inner, "~~")
    end
    if name == "td" or name == "th" then
        return inner .. " "
    end
    if name == "video" or name == "audio" or name == "iframe" or name == "svg" then
        return render_media(name, inner)
    end
    if BLOCK_TAGS[name] then
        return "\n" .. inner .. "\n"
    end
    return inner
end

local function replace_void_tags(text)
    local changed = false
    local updated = text:gsub("(<([%a][%w-]*)([^<>]-)%s*/?>)", function(full, name, attrs)
        if not VOID_TAGS[name:lower()] then
            return full
        end
        changed = true
        return render_void(name:lower(), attrs)
    end)
    return updated, changed
end

local function replace_paired_tags(text)
    local changed = false
    local updated = text:gsub("<([%a][%w-]*)([^<>]-)%s*>([^<]-)</%1>", function(name, attrs, inner)
        changed = true
        return render_paired(name:lower(), attrs, inner)
    end)
    return updated, changed
end

local function stash_region(slots, chunk)
    slots[#slots + 1] = chunk
    return "\1" .. tostring(#slots) .. "\1"
end

local function next_code_span(text, index)
    local fence = text:find("```", index, true)
    local tick = text:find("`", index, true)
    if fence and (not tick or fence <= tick) then
        return fence, "fence"
    end
    if tick then
        return tick, "tick"
    end
    return nil, nil
end

local function consume_code_span(text, kind, start_at, slots)
    if kind == "fence" then
        local close_at = text:find("```", start_at + 3, true)
        if not close_at then
            return stash_region(slots, text:sub(start_at)), nil
        end
        return stash_region(slots, text:sub(start_at, close_at + 2)), close_at + 3
    end
    local close_at = text:find("`", start_at + 1, true)
    local newline = text:find("\n", start_at + 1, true)
    if close_at and (not newline or close_at < newline) then
        return stash_region(slots, text:sub(start_at, close_at)), close_at + 1
    end
    return "`", start_at + 1
end

local function protect_regions(text)
    local slots = {}
    local parts = {}
    local index = 1
    while index <= #text do
        local next_at, kind = next_code_span(text, index)
        if not next_at then
            parts[#parts + 1] = text:sub(index)
            break
        end
        if next_at > index then
            parts[#parts + 1] = text:sub(index, next_at - 1)
        end
        local piece, next_index = consume_code_span(text, kind, next_at, slots)
        parts[#parts + 1] = piece
        if not next_index then
            break
        end
        index = next_index
    end
    return table.concat(parts), slots
end

local function restore_regions(text, slots)
    return (text:gsub("\1(%d+)\1", function(number)
        return slots[tonumber(number)] or ""
    end))
end

local function strip_comments(text)
    local parts = {}
    local index = 1
    while true do
        local start_at = text:find("<!--", index, true)
        if not start_at then
            parts[#parts + 1] = text:sub(index)
            break
        end
        if start_at > index then
            parts[#parts + 1] = text:sub(index, start_at - 1)
        end
        local close_at = text:find("-->", start_at + 4, true)
        if not close_at then
            break
        end
        index = close_at + 3
    end
    return table.concat(parts)
end

local function convert_markup(text)
    local current = strip_comments(text)
    for _ = 1, 40 do
        local without_void, void_changed = replace_void_tags(current)
        local without_paired, paired_changed = replace_paired_tags(without_void)
        current = without_paired
        if not void_changed and not paired_changed then
            break
        end
    end
    return (current:gsub("!%[(.-)%]%(([^%)]+)%)", function(alt, url)
        if alt ~= "" then
            return "*[" .. clean_label(alt) .. "]*"
        end
        local filename = filename_from_url(url)
        if filename == "" then
            return "*[image]*"
        end
        return "*[image: " .. filename .. "]*"
    end))
end

--- Turns `body` into plain text with Markdown links and italic image labels.
function M.render_body(body)
    local source = tostring(body or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local protected, slots = protect_regions(source)
    local converted = M.decode_entities(convert_markup(protected))
    converted = converted:gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n")
    converted = converted:gsub("^%s+", ""):gsub("%s+$", "")
    return restore_regions(converted, slots)
end

local function read_fence(line)
    local indent, run = line:match("^( *)(```+)")
    if not run then
        indent, run = line:match("^( *)(~~~+)")
    end
    if not run or #indent > 3 then
        return nil
    end
    return { indent = indent, char = run:sub(1, 1), length = #run, rest = line:sub(#indent + #run + 1) }
end

local function can_open_fence(fence)
    return fence.char ~= "`" or not fence.rest:find("`", 1, true)
end

local function is_closing_fence(fence, open_fence)
    return fence.char == open_fence.char and fence.length >= open_fence.length and vim.trim(fence.rest) == ""
end

local function advance_fence_state(open_fence, line)
    local fence = read_fence(line)
    if open_fence == nil then
        if fence and can_open_fence(fence) then
            return fence, true
        end
        return nil, false
    end
    if fence and is_closing_fence(fence, open_fence) then
        return nil, true
    end
    return open_fence, true
end

local RAW_HTML_TAGS = { pre = true, textarea = true, script = true, style = true }
local RAW_HTML_CLOSERS = { "</pre>", "</textarea>", "</script>", "</style>" }

-- Whether `line` closes `block` from byte `search_from` on: `$$` closes math,
-- and any of the four raw closing tags (in any case) closes a raw HTML block,
-- as in CommonMark.
local function has_block_closer(block, line, search_from)
    if block.kind == "math" then
        return line:find("$$", search_from, true) ~= nil
    end
    local lowered = line:lower()
    for _, closer in ipairs(RAW_HTML_CLOSERS) do
        if lowered:find(closer, search_from, true) ~= nil then
            return true
        end
    end
    return false
end

-- Opens the raw `<pre>`, `<textarea>`, `<script>`, or `<style>` block (up to
-- 3 spaces of indent, the tag name followed by whitespace, `>`, or the line's
-- end, as in CommonMark) or `$$` math block `line` starts, with the byte index
-- its closer search starts from (`closer_search_from`, past the opener so `$$`
-- cannot close itself).
local function open_raw_block(line)
    local indent, tag, after_tag = line:match("^( *)<(%a+)(.?)")
    local name = tag and tag:lower()
    local is_tag_end = after_tag == "" or (after_tag ~= nil and after_tag:match("[%s>]") ~= nil)
    if name ~= nil and #indent <= 3 and is_tag_end and RAW_HTML_TAGS[name] then
        return { kind = "html", tag = name, indent = indent }, #indent + #name + 2
    end
    if line:match("^%$%$") then
        return { kind = "math" }, 3
    end
    return nil, nil
end

-- Advances the fenced code and raw HTML block state past `line`. A fence
-- inside a raw block is text and a raw tag inside a fence is code.
local function advance_close_state(state, line)
    if state.raw ~= nil then
        return has_block_closer(state.raw, line, 1) and {} or state
    end
    local open_fence, is_code_line = advance_fence_state(state.fence, line)
    if is_code_line then
        return { fence = open_fence }
    end
    local opened, closer_search_from = open_raw_block(line)
    if opened ~= nil and opened.kind == "html" and not has_block_closer(opened, line, closer_search_from) then
        return { raw = opened }
    end
    return {}
end

--- Returns a copy of `lines` with a closer appended when the last fenced code
--- block (up to 3 spaces of indent, then 3 or more backticks or tildes) or raw
--- `<pre>`, `<textarea>`, `<script>`, or `<style>` block never closes, so one
--- comment's block cannot swallow the Markdown that follows it in the same
--- buffer. A fence closer keeps the opener's indent so a fence inside a list
--- item stays in that item, and a raw block gets its closing tag at the
--- opener's indent for the same reason.
function M.close_unterminated_blocks(lines)
    local state = {}
    for _, line in ipairs(lines or {}) do
        state = advance_close_state(state, line)
    end
    local closed = vim.list_extend({}, lines or {})
    if state.fence ~= nil then
        closed[#closed + 1] = state.fence.indent .. string.rep(state.fence.char, state.fence.length)
    elseif state.raw ~= nil then
        closed[#closed + 1] = state.raw.indent .. "</" .. state.raw.tag .. ">"
    end
    return closed
end

-- Lines that put the run they are in inside a list item or a block quote,
-- where a following table row could be a lazy continuation line, or inside an
-- HTML block (a line starting with `<`: `<div>` and the like run until a blank
-- line, so a following table row is raw HTML).
local CONTAINER_LINE_PATTERNS = { "^%s", "^>", "^<", "^[-*+]%s", "^[-*+]$", "^%d+[.)]%s", "^%d+[.)]$" }

local function matches_any(line, patterns)
    for _, pattern in ipairs(patterns) do
        if line:match(pattern) then
            return true
        end
    end
    return false
end

local function split_table_cells(line)
    local trimmed = vim.trim(line):gsub("\\|", "\1")
    trimmed = trimmed:gsub("^|", ""):gsub("|$", "")
    return vim.split(trimmed, "|", { plain = true })
end

-- A delimiter row has a pipe and only `-` cells (with optional `:`), and is
-- not a list item (`- | -`) or indented code (4 or more columns, or a tab in
-- its leading whitespace).
local function is_delimiter_row(line)
    if not line:find("|", 1, true) or line:match("^%s*[-*+]%s") or line:match("^    ") or line:match("^ *\t") then
        return false
    end
    for _, cell in ipairs(split_table_cells(line)) do
        if not vim.trim(cell):match("^:?%-+:?$") then
            return false
        end
    end
    return true
end

-- Whether a GFM table starts at `lines[index]`: a header row with a pipe and a
-- delimiter row after it with the same number of cells.
local function starts_table(lines, index)
    local header, delimiter = lines[index], lines[index + 1]
    if delimiter == nil or not header:find("|", 1, true) or not is_delimiter_row(delimiter) then
        return false
    end
    if matches_any(header, CONTAINER_LINE_PATTERNS) or header:match("^#") then
        return false
    end
    return #split_table_cells(header) == #split_table_cells(delimiter)
end

local function create_paragraph_run()
    return { is_empty = true, has_container = false, has_table = false }
end

-- Advances the run of non-blank lines since the last blank line past
-- `lines[index]`.
local function advance_paragraph_run(run, lines, index)
    local line = lines[index]
    if vim.trim(line) == "" then
        return create_paragraph_run()
    end
    return {
        is_empty = false,
        has_container = run.has_container or matches_any(line, CONTAINER_LINE_PATTERNS),
        has_table = run.has_table or starts_table(lines, index),
    }
end

--- Returns a copy of `lines` with a blank line before every table that starts
--- right after a non-blank line, so render-markdown draws the table's top
--- border over a real buffer line instead of a virtual line. It only does so
--- where GFM reads the same tables and paragraphs either way: tables inside
--- fenced code or raw `<pre>`-style blocks, after a list item, quote, or indented line (where the header
--- row could be a lazy continuation), after any line starting with `<` in the
--- same run (an HTML block runs until a blank line), and rows inside a table
--- are left alone.
function M.separate_tables(lines)
    local separated, close_state, run = {}, {}, create_paragraph_run()
    local source = lines or {}
    for index, line in ipairs(source) do
        local is_outside_blocks = close_state.fence == nil and close_state.raw == nil
        local can_separate = not run.is_empty and not run.has_container and not run.has_table
        if is_outside_blocks and can_separate and starts_table(source, index) then
            separated[#separated + 1] = ""
            run = create_paragraph_run()
        end
        separated[#separated + 1] = line
        run = is_outside_blocks and advance_paragraph_run(run, source, index) or run
        close_state = advance_close_state(close_state, line)
    end
    return separated
end

local MIN_REFLOW_WIDTH = 20

local KEPT_LINE_PATTERNS = {
    "^%s",
    "^#",
    "^>",
    "^<",
    "^%[[^%]]*%]:",
    "^[-*_=][-*_=%s]*$",
}

local TASK_PREFIX_PATTERNS = { "^[-*+]%s+%[[ xX]%]%s", "^%d+[.)]%s+%[[ xX]%]%s" }

local function is_reflowable_line(line)
    for _, pattern in ipairs(KEPT_LINE_PATTERNS) do
        if line:match(pattern) then
            return false
        end
    end
    return true
end

local function open_kept_block(line)
    local opened, closer_search_from = open_raw_block(line)
    if opened ~= nil and has_block_closer(opened, line, closer_search_from) then
        return nil, true
    end
    if opened == nil and line:find("|", 1, true) then
        opened = { kind = "table" }
    end
    return opened, opened ~= nil
end

local function advance_table_block(block, line)
    if vim.trim(line) == "" then
        return nil, false
    end
    local opened, closer_search_from = open_raw_block(line)
    if opened ~= nil and not has_block_closer(opened, line, closer_search_from) then
        return opened, true
    end
    return block, true
end

-- Advances the kept block (a table until a blank line, a raw `<pre>`,
-- `<textarea>`, `<script>`, or `<style>` block until its closing tag, or `$$`
-- math until the closing `$$`) past `line`, and says whether `line` is in one.
-- A raw block or math opener inside a table switches to that block.
local function advance_kept_block(block, line)
    if block == nil then
        return open_kept_block(line)
    end
    if block.kind == "table" then
        return advance_table_block(block, line)
    end
    if has_block_closer(block, line, 1) then
        return nil, true
    end
    return block, true
end

-- Advances the fenced code and kept block state past `line`, and says whether
-- `line` must be kept whole. Fences only open outside raw HTML and math.
local function advance_reflow_state(state, line)
    if state.block == nil or state.block.kind == "table" then
        local open_fence, is_code_line = advance_fence_state(state.fence, line)
        if is_code_line then
            return { fence = open_fence, block = nil }, true
        end
    end
    local block, is_kept_line = advance_kept_block(state.block, line)
    return { fence = nil, block = block }, is_kept_line
end

local function can_start_continuation(word)
    return word:match("^[%w\128-\255%(\"'!]") ~= nil and word:match("^%d+[.)]$") == nil
end

local function list_words(line)
    local words = {}
    for start_at, text, after_at in line:gmatch("()(%S+)()") do
        words[#words + 1] = { start_at = start_at, end_at = after_at - 1, text = text }
    end
    return words
end

local function has_odd_backticks(text)
    local _, count = text:gsub("`", "")
    return count % 2 == 1
end

-- The index of the first word a line may break before: never before a line's
-- second word (the first word after a list marker), or before the first word
-- after a task checkbox.
local function find_first_break_index(line)
    for _, pattern in ipairs(TASK_PREFIX_PATTERNS) do
        local task_prefix = line:match(pattern)
        if task_prefix then
            return #list_words(task_prefix) + 2
        end
    end
    return 3
end

local function can_break_before(word, previous_word, is_in_code)
    return not is_in_code and previous_word.text:sub(-1) ~= "\\" and can_start_continuation(word.text)
end

-- Splits `line` at spaces into pieces at most `width` cells wide where it
-- may break. The piece's width is kept as a running sum (each gap and word
-- measured from the column it starts at within the piece, so a tab counts as
-- it would when measuring the whole piece) rather than re-measuring the
-- growing piece for every word.
local function split_line(line, width)
    local pieces, piece_start, piece_width, previous_word, is_in_code = {}, 1, 0, nil, false
    local first_break_index = find_first_break_index(line)
    for index, word in ipairs(list_words(line)) do
        local gap_start = previous_word and previous_word.end_at + 1 or piece_start
        local candidate_width = piece_width + vim.fn.strdisplaywidth(line:sub(gap_start, word.end_at), piece_width)
        local is_too_wide = candidate_width > width
        if index >= first_break_index and is_too_wide and can_break_before(word, previous_word, is_in_code) then
            pieces[#pieces + 1] = line:sub(piece_start, previous_word.end_at)
            piece_start = word.start_at
            candidate_width = vim.fn.strdisplaywidth(word.text)
        end
        piece_width = candidate_width
        is_in_code = is_in_code ~= has_odd_backticks(word.text)
        previous_word = word
    end
    pieces[#pieces + 1] = line:sub(piece_start)
    return pieces
end

--- Returns a copy of `lines` where each paragraph or list item line wider than
--- `width` display cells is split at spaces into soft line breaks, so the
--- Markdown means the same. Fenced code, tables (and every line after a `|` row
--- until a blank line), raw `<pre>`, `<textarea>`, `<script>`, and `<style>`
--- blocks, `$$` math blocks, headings, quotes, HTML, link definitions, thematic
--- breaks, and indented lines are kept whole. A line never breaks before a word
--- that could start a block, inside an inline code span, right after a word
--- ending in `\`, before a line's second word (the first word after a list
--- marker), or before the first word after a task checkbox. A raw block or
--- math opener inside a table ends the table and starts that block. Widths
--- under 20 (or nil) do nothing.
function M.reflow_markdown_lines(lines, width)
    local reflowed, state = {}, {}
    local is_too_narrow = type(width) ~= "number" or width < MIN_REFLOW_WIDTH
    for _, line in ipairs(lines or {}) do
        local is_kept_line
        state, is_kept_line = advance_reflow_state(state, line)
        if is_too_narrow or is_kept_line or vim.fn.strdisplaywidth(line) <= width or not is_reflowable_line(line) then
            reflowed[#reflowed + 1] = line
        else
            vim.list_extend(reflowed, split_line(line, width))
        end
    end
    return reflowed
end

return M
