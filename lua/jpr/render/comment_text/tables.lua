-- Pure GFM table separation: a blank line before every table that follows a
-- non-blank line, wherever GFM reads the same Markdown either way.
local block_state = require("jpr.render.comment_text.block_state")

local M = {}

-- Lines that put the run they are in inside a list item or a block quote,
-- where a following table row could be a lazy continuation line, or inside an
-- HTML block (a line starting with `<`: `<div>` and the like run until a blank
-- line, so a following table row is raw HTML).
local CONTAINER_LINE_PATTERNS = { "^%s", "^>", "^<", "^[-*+]%s", "^[-*+]$", "^%d+[.)]%s", "^%d+[.)]$" }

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
-- delimiter row after it with the same number of cells. A header row that is
-- a heading, list item, quote, HTML line, or indented line never starts a
-- table.
local function starts_table(lines, index)
    local header, delimiter = lines[index], lines[index + 1]
    if delimiter == nil or not header:find("|", 1, true) or not is_delimiter_row(delimiter) then
        return false
    end
    if block_state.matches_any(header, CONTAINER_LINE_PATTERNS) or header:match("^#") then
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
        has_container = run.has_container or block_state.matches_any(line, CONTAINER_LINE_PATTERNS),
        has_table = run.has_table or starts_table(lines, index),
    }
end

--- Returns a copy of `lines` with a blank line before every table that starts
--- right after a non-blank line, so render-markdown draws the table's top
--- border over a real buffer line instead of a virtual line. It only does so
--- where GFM reads the same tables and paragraphs either way. Tables inside
--- fenced code or raw `<pre>`-style blocks are left alone. So is a table after
--- a list item, quote, or indented line, where the header row could be a lazy
--- continuation. So is a table after any line starting with `<` in the same
--- run, since an HTML block runs until a blank line. Rows inside a table are
--- never separated.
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
        close_state = block_state.advance_close_state(close_state, line)
    end
    return separated
end

return M
