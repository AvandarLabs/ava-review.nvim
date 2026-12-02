-- Pure removal of the CommonMark link reference definitions no link in the
-- same body uses. GitHub never shows a definition, but bots append unused ones
-- (Vercel's `[vc]: #...` blob, Supabase's `[supa]:...`) that would otherwise be
-- drawn as raw text. Referenced definitions stay so links resolve.

local block_state = require("jpr.render.comment_text.block_state")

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

--- Returns the label key of the single-line definition on `line` (up to 3
--- spaces of indent, `[label]:`, a non-empty destination, and an optional
--- title), or nil when `line` is not one.
local function read_definition_key(line)
    local indent, label, after_colon = line:match("^( *)%[([^%[%]]+)%]:(.*)$")
    if label == nil or #indent > 3 or vim.trim(label) == "" then
        return nil
    end
    local destination_text = after_colon:gsub("^%s+", "")
    local destination = read_destination(destination_text)
    if destination == nil or not is_valid_text_after_destination(destination_text:sub(#destination + 1)) then
        return nil
    end
    return build_label_key(label)
end

--- Whether a definition may start on the line after `line`: a definition
--- cannot interrupt a paragraph, so only a blank line, a heading, a full HTML
--- comment, or another definition may come right before one.
local function can_precede_definition(line)
    local heading_marks = line:match("^ ? ? ?(#+)%s") or line:match("^ ? ? ?(#+)$")
    return vim.trim(line) == ""
        or (heading_marks ~= nil and #heading_marks <= 6)
        or line:match("^%s*<!%-%-.*%-%->%s*$") ~= nil
end

--- Whether `next_line` starts a title, so the definition before it may own a
--- title on the next line and is kept rather than half removed.
local function starts_title(next_line)
    return next_line ~= nil and vim.trim(next_line):match("^[\"'(]") ~= nil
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

local function is_block_line(state_before, state_after)
    return state_before.fence ~= nil or state_before.raw ~= nil or state_after.fence ~= nil or state_after.raw ~= nil
end

--- Classifies each line as a strippable definition (its label key), a line
--- that is never stripped (`false`: code, raw block, or a definition whose
--- title may follow), or other text (nil), and collects the text links live in.
local function classify_lines(lines)
    local definition_keys, text_lines = {}, {}
    local state, may_start_definition = {}, true
    for index, line in ipairs(lines) do
        local state_after = block_state.advance_close_state(state, build_block_view(state, line))
        local key = nil
        if not is_block_line(state, state_after) then
            key = may_start_definition and read_definition_key(line) or nil
        end
        if is_block_line(state, state_after) or (key ~= nil and starts_title(lines[index + 1])) then
            definition_keys[index] = false
        else
            definition_keys[index] = key
        end
        if definition_keys[index] == nil then
            text_lines[#text_lines + 1] = line
        end
        may_start_definition = key ~= nil or definition_keys[index] == false or can_precede_definition(line)
        state = state_after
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
--- paragraph), a bare destination with unbalanced parentheses, and a
--- definition followed by a line that starts a title are all kept. The full
--- rules and limits are in `docs/decisions.md`.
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
