-- Pure removal of the CommonMark link reference definitions no link in the
-- same body uses. GitHub never shows a definition, but bots append unused ones
-- (Vercel's `[vc]: #...` blob, Supabase's `[supa]:...`) that would otherwise be
-- drawn as raw text. Referenced definitions stay so links resolve.

local block_state = require("ava-review.render.comment_text.block_state")

local M = {}

-- A whole single-line title: double-quoted, single-quoted, or parenthesized.
local TITLE_PATTERNS = { '^"[^"]*"$', "^'[^']*'$", "^%([^()]*%)$" }
-- A list item marker (`-`, `*`, `+`, `1.`, `1)`) followed by a code fence.
local LIST_FENCE_PATTERNS = { "^ *[-*+] +()[`~][`~][`~]", "^ *%d+[.)] +()[`~][`~][`~]" }

--- Builds the matching key for a link label: case-insensitive, with internal
--- whitespace collapsed and the ends trimmed, as in CommonMark.
local function build_label_key(label)
    return vim.trim((label:gsub("%s+", " "))):lower()
end

--- Whether a bare destination's unescaped parentheses balance, as CommonMark
--- requires (`foo(bar` is paragraph text, `foo(bar)` a destination).
local function has_balanced_parentheses(destination)
    local depth, index = 0, 1
    while index <= #destination do
        local character = destination:sub(index, index)
        if character == "\\" then
            index = index + 1
        elseif character == "(" then
            depth = depth + 1
        elseif character == ")" then
            depth = depth - 1
            if depth < 0 then
                return false
            end
        end
        index = index + 1
    end
    return depth == 0
end

local function is_valid_text_after_destination(text_after_destination)
    if vim.trim(text_after_destination) == "" then
        return true
    end
    local separator = text_after_destination:match("^%s+")
    return separator ~= nil and block_state.matches_any(vim.trim(text_after_destination), TITLE_PATTERNS)
end

local function read_destination(destination_text)
    local bracketed = destination_text:match("^<[^<>]+>")
    if bracketed ~= nil then
        return bracketed
    end
    local bare = destination_text:match("^[^%s<]+")
    return bare ~= nil and has_balanced_parentheses(bare) and bare or nil
end

--- Whether `label` is one this module can match safely: not blank, not ending
--- in an escaped `]` (an odd run of backslashes), and ASCII only, since
--- `string.lower` cannot fold other characters as CommonMark does.
local function is_supported_label(label)
    local trailing_backslashes = label:match("\\*$")
    return vim.trim(label) ~= "" and #trailing_backslashes % 2 == 0 and not label:find("[\128-\255]")
end

--- Returns the label key of the single-line definition on `line` (up to 3
--- spaces of indent, `[label]:`, a non-empty destination, and an optional
--- title), or nil when `line` is not one.
local function read_definition_key(line)
    local indent, label, after_colon = line:match("^( *)%[([^%[%]]+)%]:(.*)$")
    if label == nil or #indent > 3 or not is_supported_label(label) or line:find("-->", 1, true) then
        return nil
    end
    local destination_text = after_colon:gsub("^%s+", "")
    local destination = read_destination(destination_text)
    if destination == nil or not is_valid_text_after_destination(destination_text:sub(#destination + 1)) then
        return nil
    end
    return build_label_key(label)
end

--- Returns whether a non-definition `line` (blank line, ATX heading, or
--- single-line HTML comment) may precede a link reference definition without
--- being interrupted as paragraph text.
local function can_precede_definition(line)
    local heading_marks = line:match("^ ? ? ?(#+)%s") or line:match("^ ? ? ?(#+)$")
    return vim.trim(line) == ""
        or (heading_marks ~= nil and #heading_marks <= 6)
        or line:match("^ ? ? ?<!%-%-.*%-%->%s*$") ~= nil
end

--- Whether `next_line` may belong to the definition `line`, or change
--- meaning without it: a title starting on the next line, an indented line
--- that could become indented code or a lazy continuation, or any text after
--- an indented definition (inside a list item, removing it could turn that
--- text into a lazy continuation). Such a definition is kept.
local function may_continue_definition(line, next_line)
    if next_line == nil or vim.trim(next_line) == "" then
        return false
    end
    return line:match("^%s") ~= nil or next_line:match("^%s") ~= nil or vim.trim(next_line):match("^[\"'(]") ~= nil
end

--- Advances whether an HTML comment is open past `line`, the way
--- `render_body` strips comments: from `<!--` to the next `-->`, across lines.
local function advance_comment_state(is_open, line)
    local index = 1
    while true do
        local marker = is_open and "-->" or "<!--"
        local found_at = line:find(marker, index, true)
        if found_at == nil then
            return is_open
        end
        index = found_at + #marker
        is_open = not is_open
    end
end

--- Returns `line` as the block state should read it: outside a block, a fence
--- opened on a list item line (`- ```` or `1. ~~~`) loses its list marker so
--- the fence is seen and its contents are never taken for definitions.
local function build_block_view(state, line)
    if state.fence ~= nil or state.raw ~= nil then
        return line
    end
    for _, pattern in ipairs(LIST_FENCE_PATTERNS) do
        local fence_start = line:match(pattern)
        if fence_start ~= nil then
            return line:sub(fence_start)
        end
    end
    return line
end

--- Advances the fenced code, raw HTML, and `$$` display math block state past
--- `line` and returns the updated state table.
local function advance_block_state(state, line)
    if state.math ~= nil then
        return block_state.has_block_closer(state.math, line, 1) and {} or state
    end
    local block_view = build_block_view(state, line)
    local state_after = block_state.advance_close_state(state, block_view)
    if state.fence ~= nil or state.raw ~= nil or next(state_after) ~= nil then
        return state_after
    end
    -- `block_state.advance_close_state` does not track math, so an unclosed `$$`
    -- opener is tracked here.
    local opened, closer_search_from = block_state.open_raw_block(block_view)
    if opened ~= nil and opened.kind == "math" and not block_state.has_block_closer(opened, line, closer_search_from) then
        return { math = opened }
    end
    return state_after
end

local function is_block_line(state_before, state_after)
    for _, state in ipairs({ state_before, state_after }) do
        if state.fence ~= nil or state.raw ~= nil or state.math ~= nil then
            return true
        end
    end
    return false
end

--- Advances `scan` (block state, open comment, whether a definition may start)
--- past `line` and returns its class: a label key for a strippable definition,
--- `false` for a line that is never stripped (code, raw HTML, math, an HTML
--- comment, or a definition the next line may continue), or nil for text.
local function classify_line(scan, line, next_line)
    if scan.is_in_comment then
        scan.is_in_comment = advance_comment_state(true, line)
        scan.may_start_definition = false
        return false
    end
    local state_after = advance_block_state(scan.block, line)
    local is_block = is_block_line(scan.block, state_after)
    scan.block = state_after
    if is_block then
        scan.may_start_definition = true
        return false
    end
    scan.is_in_comment = advance_comment_state(false, line)
    if scan.is_in_comment then
        scan.may_start_definition = false
        return false
    end
    local key = scan.may_start_definition and read_definition_key(line) or nil
    scan.may_start_definition = key ~= nil or can_precede_definition(line)
    if key ~= nil and may_continue_definition(line, next_line) then
        return false
    end
    return key
end

--- Scans `lines` and returns `definition_keys, searchable_text`, where each
--- `definition_keys[index]` holds a strippable definition's label key (`false`
--- or `nil` otherwise) and `searchable_text` joins all non-strippable lines so
--- references in uncertain lines keep their definitions.
local function classify_lines(lines)
    local definition_keys, text_lines = {}, {}
    local scan = { block = {}, is_in_comment = false, may_start_definition = true }
    for index, line in ipairs(lines) do
        -- A key is strippable, `false` is never stripped, nil is plain text.
        definition_keys[index] = classify_line(scan, line, lines[index + 1])
        if type(definition_keys[index]) ~= "string" then
            text_lines[#text_lines + 1] = line
        end
    end
    return definition_keys, table.concat(text_lines, "\n")
end

local function collect_used_keys(text)
    local used_keys = {}
    for label in text:gmatch("%[([^%[%]]+)%]") do
        used_keys[build_label_key(label)] = true
    end
    return used_keys
end

--- Returns a copy of `lines` without the single-line link reference
--- definitions that no `[text][label]`, `[label][]`, or `[label]` link in the
--- same lines uses. Every uncertain case keeps the line: lines in fenced code
--- (including a fence opened on a list item line) or raw HTML blocks, a
--- `[x]: y` line right after paragraph text (a definition cannot interrupt a
--- paragraph), lines in `$$` math or an HTML comment, a bare destination with
--- unbalanced parentheses, a label ending in an escaped `]` or holding
--- non-ASCII characters, a definition followed by a title or an indented
--- line, and an indented definition followed by any text are all kept. The
--- full rules and limits are in `docs/decisions.md`.
function M.strip_unused_link_definitions(lines)
    local definition_keys, text = classify_lines(lines or {})
    local used_keys = collect_used_keys(text)
    local kept = {}
    for index, line in ipairs(lines or {}) do
        local key = definition_keys[index]
        if not key or used_keys[key] then
            kept[#kept + 1] = line
        end
    end
    return kept
end

return M
