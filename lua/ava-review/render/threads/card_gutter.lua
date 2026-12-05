-- Pure 'statuscolumn' text for PR conversation comment cards. The gutter draws
-- each card's rounded left edge on every screen row, so soft-wrapped rows and
-- virtual lines keep their rail. A reply card nests by drawing its rail
-- REPLY_RAIL_OFFSET cells right inside the same five cells, so reply text
-- starts at the same column as root text on every screen row.
local M = {}

--- Width in cells of the conversation gutter; buffer text starts right after it.
M.GUTTER_WIDTH = 5

local REPLY_RAIL_OFFSET = 2

local ROOT_GROUPS = { line = "AvaReviewCommentCardLine", gutter = "AvaReviewCommentGutter", rail = "AvaReviewCommentRail" }
local REPLY_GROUPS = { line = "AvaReviewCommentReplyCardLine", gutter = "AvaReviewCommentReplyGutter", rail = "AvaReviewCommentReplyRail" }
local ROOT_PREFIXES = { top = "╭─── ", inner = "│    ", bottom = "╰────" }
local ROOT_HEAVY_PREFIXES = { top = "┎─── ", inner = "┃    " }
local REPLY_PREFIXES = { top = "╭─ ", inner = "│  ", bottom = "╰──" }
local REPLY_HEAVY_PREFIXES = { top = "┎─ ", inner = "┃  " }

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

local function pick_prefix(part, is_reply, is_heavy)
    local heavy_prefixes = is_reply and REPLY_HEAVY_PREFIXES or ROOT_HEAVY_PREFIXES
    local prefixes = is_reply and REPLY_PREFIXES or ROOT_PREFIXES
    return (is_heavy and heavy_prefixes[part]) or prefixes[part]
end

--- Builds the 'statuscolumn' format string for one screen row. `card_line` is
--- `{ part = "top"|"inner"|"bottom", is_reply }`, or nil outside a card.
--- `options.virtnum` is `v:virtnum` (positive on wrapped rows, negative on
--- virtual lines) and `options.is_cursor_line` draws the cursor line's rail heavy.
function M.build_gutter_text(card_line, options)
    options = options or {}
    local virtnum = tonumber(options.virtnum) or 0
    local part = card_line and pick_row_part(card_line.part, virtnum) or nil
    if part == nil then
        return build_item("Normal", string.rep(" ", M.GUTTER_WIDTH))
    end
    local groups = M.pick_card_groups(card_line.is_reply)
    local is_heavy = options.is_cursor_line == true and virtnum >= 0
    local prefix = pick_prefix(part, card_line.is_reply, is_heavy)
    local edge_group = part == "bottom" and groups.rail or groups.gutter
    if not card_line.is_reply then
        return build_item(edge_group, prefix)
    end
    return build_item("Normal", string.rep(" ", REPLY_RAIL_OFFSET)) .. build_item(edge_group, prefix)
end

return M
