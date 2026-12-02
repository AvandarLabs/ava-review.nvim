-- Pure removal of the CommonMark link reference definitions no link in the
-- same body uses. GitHub never shows a definition, but bots append unused ones
-- (Vercel's `[vc]: #...` blob, Supabase's `[supa]:...`) that would otherwise be
-- drawn as raw text. Referenced definitions stay so links resolve.

local block_state = require("jpr.render.comment_text.block_state")

local M = {}

local TITLE_PATTERNS = { '^"[^"]*"$', "^'[^']*'$", "^%([^()]*%)$" }

--- Builds the matching key for a link label: case-insensitive, with internal
--- whitespace collapsed and the ends trimmed, as in CommonMark.
local function build_label_key(label)
    return vim.trim((label:gsub("%s+", " "))):lower()
end

local function is_valid_rest(rest)
    if vim.trim(rest) == "" then
        return true
    end
    local separator = rest:match("^%s+")
    return separator ~= nil and block_state.matches_any(vim.trim(rest), TITLE_PATTERNS)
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
    local destination = destination_text:match("^<[^<>]+>") or destination_text:match("^[^%s<]+")
    if destination == nil or not is_valid_rest(destination_text:sub(#destination + 1)) then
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

local function is_block_line(state_before, state_after)
    return state_before.fence ~= nil or state_before.raw ~= nil or state_after.fence ~= nil or state_after.raw ~= nil
end

--- Classifies each line as a definition (its label key), a code or raw block
--- line (`false`), or other text (nil), and collects the text that links live in.
local function classify_lines(lines)
    local definition_keys, text_lines = {}, {}
    local state, may_start_definition = {}, true
    for index, line in ipairs(lines) do
        local state_after = block_state.advance_close_state(state, line)
        local key = nil
        if is_block_line(state, state_after) then
            definition_keys[index] = false
        else
            key = may_start_definition and read_definition_key(line) or nil
            definition_keys[index] = key
            if key == nil then
                text_lines[#text_lines + 1] = line
            end
        end
        may_start_definition = definition_keys[index] == false or key ~= nil or can_precede_definition(line)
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
--- same lines uses. Lines in fenced code or raw HTML blocks, and a `[x]: y`
--- line right after paragraph text (a definition cannot interrupt a
--- paragraph), are never definitions.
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
