-- Pure Markdown reflow: long paragraph and list item lines split at spaces
-- into soft line breaks, with block constructs kept whole so the Markdown
-- means the same.
local block_state = require("jpr.render.comment_text.block_state")

local M = {}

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
    local opened, closer_search_from = block_state.open_raw_block(line)
    if opened ~= nil and block_state.has_block_closer(opened, line, closer_search_from) then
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
    local opened, closer_search_from = block_state.open_raw_block(line)
    if opened ~= nil and not block_state.has_block_closer(opened, line, closer_search_from) then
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
    if block_state.has_block_closer(block, line, 1) then
        return nil, true
    end
    return block, true
end

-- Advances the fenced code and kept block state past `line`, and says whether
-- `line` must be kept whole. Fences only open outside raw HTML and math.
local function advance_reflow_state(state, line)
    if state.block == nil or state.block.kind == "table" then
        local open_fence, is_code_line = block_state.advance_fence_state(state.fence, line)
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
