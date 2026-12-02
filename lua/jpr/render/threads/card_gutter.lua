-- Pure 'statuscolumn' text for PR conversation comment cards. The gutter draws
-- each card's rounded left edge on every screen row, so soft-wrapped rows keep
-- their rail. A reply card is the root card's shape shifted right by
-- REPLY_INDENT cells: the gutter draws its first GUTTER_WIDTH cells and an
-- inline chunk at column 0 draws the rest on each line's first screen row.
local M = {}

--- Width in cells of the conversation gutter; buffer text starts right after it.
M.GUTTER_WIDTH = 5

--- How many cells a reply card (rail and text) sits right of a root card.
M.REPLY_INDENT = 2

local ROOT_GROUPS = { line = "JprCommentCardLine", gutter = "JprCommentGutter", rail = "JprCommentRail" }
local REPLY_GROUPS = { line = "JprCommentReplyCardLine", gutter = "JprCommentReplyGutter", rail = "JprCommentReplyRail" }
local ROOT_PREFIXES = { top = "╭─── ", inner = "│    ", bottom = "╰────" }
local HEAVY_PREFIXES = { top = "┎─── ", inner = "┃    " }
local REPLY_CHUNK_GROUPS = { top = REPLY_GROUPS.gutter, inner = REPLY_GROUPS.line, bottom = REPLY_GROUPS.rail }

--- Picks the `{ line, gutter, rail }` highlight groups for a root or reply
--- card: `line` is the background-only group its lines are painted with.
function M.pick_card_groups(is_reply)
    return is_reply and REPLY_GROUPS or ROOT_GROUPS
end

local function build_item(group, text)
    return "%#" .. group .. "#" .. text
end

local function pick_row_part(part, virtnum)
    if virtnum == 0 then
        return part
    end
    return part ~= "bottom" and "inner" or nil
end

--- Builds the 'statuscolumn' format string for one screen row. `card_line` is
--- `{ part = "top"|"inner"|"bottom", is_reply }`, or nil outside a card.
--- `opts.virtnum` is `v:virtnum` (positive on wrapped rows, negative on virtual
--- lines) and `opts.is_cursor_line` draws the cursor line's rail heavy.
function M.build_gutter_text(card_line, opts)
    local options = opts or {}
    local virtnum = tonumber(options.virtnum) or 0
    local part = card_line and pick_row_part(card_line.part, virtnum) or nil
    if part == nil then
        return build_item("Normal", string.rep(" ", M.GUTTER_WIDTH))
    end
    local groups = M.pick_card_groups(card_line.is_reply)
    local is_heavy = options.is_cursor_line == true and virtnum >= 0
    local prefix = (is_heavy and HEAVY_PREFIXES[part]) or ROOT_PREFIXES[part]
    local edge_group = part == "bottom" and groups.rail or groups.gutter
    if not card_line.is_reply then
        return build_item(edge_group, prefix)
    end
    local shown_prefix = vim.fn.strcharpart(prefix, 0, M.GUTTER_WIDTH - M.REPLY_INDENT)
    return build_item("Normal", string.rep(" ", M.REPLY_INDENT)) .. build_item(edge_group, shown_prefix)
end

--- Creates the inline `{ text, group }` chunk that draws the last REPLY_INDENT
--- cells of a reply card's prefix for `part` on a line's first screen row.
function M.create_reply_indent_chunk(part)
    local text = vim.fn.strcharpart(ROOT_PREFIXES[part], M.GUTTER_WIDTH - M.REPLY_INDENT)
    return { text, REPLY_CHUNK_GROUPS[part] }
end

return M
