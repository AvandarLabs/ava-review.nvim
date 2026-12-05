-- Pure: turns the engine's FileDiffView into extmark specs for a unified
-- overlay, and a base text into buffer lines. No windows or buffers here.
local M = {}

--- `text` as buffer lines: split on newlines, without the empty line a final
--- newline leaves and without carriage returns, as a buffer read with
--- `fileformat=dos` shows none either.
function M.text_to_lines(text)
    if not text or text == "" then
        return {}
    end
    local lines = vim.split(text, "\n", { plain = true })
    if lines[#lines] == "" then
        lines[#lines] = nil
    end
    for index, line in ipairs(lines) do
        lines[index] = line:gsub("\r$", "")
    end
    return lines
end

--- The cells a tab-free `run` takes in a virtual line, where a control
--- character (a byte below 0x20, or DEL) is drawn as two cells (`^[`, `^@`).
local function get_width_from_run(run)
    -- `nvim_strwidth` counts a control character as one cell and stops at a
    -- NUL, so they are counted here and the rest is measured in one call.
    -- Control bytes never occur inside a multibyte UTF-8 sequence, so
    -- removing them leaves the rest intact.
    local printable, control_count = run:gsub("[%z\1-\31\127]", "")
    return vim.api.nvim_strwidth(printable) + 2 * control_count
end

--- `text` with tabs expanded to `tabstop` columns, starting at display
--- column `column`; returns the text and the column after it. Each NUL
--- becomes "\n", which a virtual line draws as `^@` (two cells, as counted);
--- a NUL itself would end the chunk there.
local function expand_tabs(text, tabstop, column)
    -- Plain Lua string functions only: a Vimscript call would turn text
    -- holding a NUL into a Blob and fail.
    local parts, position = {}, 1
    while true do
        local tab_position = text:find("\t", position, true)
        local run = text:sub(position, tab_position and tab_position - 1 or #text)
        parts[#parts + 1] = (run:gsub("%z", "\n"))
        column = column + get_width_from_run(run)
        if not tab_position then
            return table.concat(parts), column
        end
        local spaces = tabstop - (column % tabstop)
        parts[#parts + 1] = (" "):rep(spaces)
        column = column + spaces
        position = tab_position + 1
    end
end

local function collect_sorted_boundaries(text_length, words, syntax_spans)
    local seen = { [0] = true, [text_length] = true }
    local points = { 0, text_length }
    local function add_point(offset)
        local clamped = math.max(0, math.min(text_length, offset))
        if not seen[clamped] then
            seen[clamped] = true
            points[#points + 1] = clamped
        end
    end
    for _, word in ipairs(words or {}) do
        add_point(word.start)
        add_point(word["end"])
    end
    for _, span in ipairs(syntax_spans or {}) do
        add_point(span.col_start)
        add_point(span.col_end)
    end
    table.sort(points)
    return points
end

local function sort_words_by_start(words)
    local sorted = {}
    for index, word in ipairs(words or {}) do
        sorted[index] = word
    end
    table.sort(sorted, function(left, right)
        return left.start < right.start
    end)
    return sorted
end

local function sort_syntax_spans(syntax_spans)
    local indexed = {}
    for index, span in ipairs(syntax_spans or {}) do
        indexed[index] = {
            col_start = span.col_start,
            col_end = span.col_end,
            hl_group = span.hl_group,
            order = index,
        }
    end
    table.sort(indexed, function(left, right)
        if left.col_start ~= right.col_start then
            return left.col_start < right.col_start
        end
        return left.order < right.order
    end)
    return indexed
end

local function pick_active_syntax_foreground(active_spans, segment_start, fallback_foreground)
    local write_index = 1
    local best_order = -1
    local resolved_foreground = fallback_foreground
    for read_index = 1, #active_spans do
        local span = active_spans[read_index]
        if span.col_end > segment_start then
            active_spans[write_index] = span
            write_index = write_index + 1
            if span.order > best_order then
                best_order = span.order
                resolved_foreground = span.hl_group
            end
        end
    end
    for clear_index = write_index, #active_spans do
        active_spans[clear_index] = nil
    end
    return resolved_foreground
end

local function append_styled_removed_chunks(removed, options, add_chunk)
    local boundaries = collect_sorted_boundaries(#removed.text, removed.words, options.syntax_spans)
    local sorted_words = sort_words_by_start(removed.words)
    local sorted_spans = sort_syntax_spans(options.syntax_spans)
    local word_index, span_index, active_spans = 1, 1, {}
    for index = 1, #boundaries - 1 do
        local segment_start = boundaries[index]
        local segment_end = boundaries[index + 1]
        if segment_end > segment_start then
            while word_index <= #sorted_words and sorted_words[word_index]["end"] <= segment_start do
                word_index = word_index + 1
            end
            local current_word = sorted_words[word_index]
            local is_changed_word = current_word ~= nil and current_word.start <= segment_start and current_word["end"] >= segment_end
            while span_index <= #sorted_spans and sorted_spans[span_index].col_start <= segment_start do
                if sorted_spans[span_index].col_end > segment_start then
                    active_spans[#active_spans + 1] = sorted_spans[span_index]
                end
                span_index = span_index + 1
            end
            local background_group = is_changed_word and "AvaReviewDiffDeleteText" or "AvaReviewDiffDelete"
            local resolved_foreground = pick_active_syntax_foreground(active_spans, segment_start, options.fg_group)
            local highlight = resolved_foreground and { background_group, resolved_foreground } or background_group
            add_chunk(removed.text:sub(segment_start + 1, segment_end), highlight)
        end
    end
end

--- One removed line as virtual-text chunks: the line in the removed color,
--- its changed words in the stronger one, padded to `options.width` so the color
--- spans the window. options: { width, tabstop, fg_group?, syntax_spans? }.
function M.removed_line_to_chunks(removed, options)
    local chunks, column = {}, 0
    local function add_chunk(text, group)
        if text ~= "" then
            local expanded
            expanded, column = expand_tabs(text, options.tabstop, column)
            chunks[#chunks + 1] = { expanded, group }
        end
    end
    if options.fg_group or (options.syntax_spans and #options.syntax_spans > 0) then
        append_styled_removed_chunks(removed, options, add_chunk)
    else
        local position = 1
        for _, word in ipairs(removed.words or {}) do
            add_chunk(removed.text:sub(position, word.start), "AvaReviewDiffDelete")
            add_chunk(removed.text:sub(word.start + 1, word["end"]), "AvaReviewDiffDeleteText")
            position = word["end"] + 1
        end
        add_chunk(removed.text:sub(position), "AvaReviewDiffDelete")
    end
    if column < options.width then
        chunks[#chunks + 1] = { (" "):rep(options.width - column), "AvaReviewDiffDelete" }
    end
    if #chunks == 0 then
        chunks[1] = { "", "AvaReviewDiffDelete" }
    end
    return chunks
end

--- The extmarks that draw `diff` on a buffer of `line_count` lines, as
--- { line, col, opts } with 0-based lines and byte columns. options: { width,
--- tabstop, removed_fg_group?, removed_syntax_by_block? } of the window, for
--- the removed lines. An added line past the end (the buffer was shortened
--- since its last save) is left out.
function M.create_extmarks_from_diff(diff, line_count, options)
    local marks = {}
    for _, added in ipairs(diff.added or {}) do
        local line = added.line - 1
        if line < line_count then
            marks[#marks + 1] = { line = line, col = 0, opts = { line_hl_group = "AvaReviewDiffAdd" } }
            for _, word in ipairs(added.words or {}) do
                marks[#marks + 1] =
                    { line = line, col = word.start, opts = { end_col = word["end"], hl_group = "AvaReviewDiffAddText" } }
            end
        end
    end
    local syntax_by_block = options.removed_syntax_by_block or {}
    for block_index, block in ipairs(diff.removed or {}) do
        local block_spans = syntax_by_block[block_index] or {}
        local virt_lines = {}
        for line_index, removed in ipairs(block.lines) do
            local line_options = {
                width = options.width,
                tabstop = options.tabstop,
                fg_group = options.removed_fg_group,
                syntax_spans = block_spans[line_index],
            }
            virt_lines[#virt_lines + 1] = M.removed_line_to_chunks(removed, line_options)
        end
        local is_past_end = block.above > line_count
        marks[#marks + 1] = {
            line = is_past_end and math.max(line_count - 1, 0) or block.above - 1,
            col = 0,
            opts = { virt_lines = virt_lines, virt_lines_above = not is_past_end },
        }
    end
    return marks
end

return M
