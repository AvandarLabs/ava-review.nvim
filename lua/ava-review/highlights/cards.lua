-- Derived highlight groups for PR conversation comment cards, recomputed from
-- the user-overridable source groups (`AvaReviewCommentCard`, `AvaReviewCommentReplyCard`,
-- `AvaReviewCommentRail`, `AvaReviewCommentReplyRail`) on every `define_highlights`.
local M = {}

-- The 'statuscolumn' groups: the rail's foreground on the card's background.
local CARD_GUTTER_SOURCES = {
    AvaReviewCommentGutter = { rail = "AvaReviewCommentRail", card = "AvaReviewCommentCard" },
    AvaReviewCommentReplyGutter = { rail = "AvaReviewCommentReplyRail", card = "AvaReviewCommentReplyCard" },
}

-- The background-only groups card lines are painted with, from their source
-- card groups. A line_hl_group's foreground would cover every character of
-- the line, hiding the header's author and date colors and Markdown colors.
local CARD_LINE_SOURCES = {
    AvaReviewCommentCardLine = "AvaReviewCommentCard",
    AvaReviewCommentReplyCardLine = "AvaReviewCommentReplyCard",
}

--- Creates the spec for a card gutter group: `rail_highlight`'s foreground on
--- `card_highlight`'s background. A 'statuscolumn' item takes exactly one
--- highlight group, so the rail cannot be stacked over the card there.
function M.create_gutter_highlight_from_rail_and_card(rail_highlight, card_highlight)
    return {
        fg = rail_highlight.fg,
        ctermfg = rail_highlight.ctermfg,
        bg = card_highlight.bg,
        ctermbg = card_highlight.ctermbg,
    }
end

--- Creates the spec for a card line group: only `card_highlight`'s
--- background, so text on card lines keeps its own foreground.
function M.create_card_line_highlight_from_card(card_highlight)
    return { bg = card_highlight.bg, ctermbg = card_highlight.ctermbg }
end

--- Sets the derived gutter and card line groups from their current source
--- groups. They are always overwritten, so they are not user-overridable.
function M.apply_card_highlights()
    for group_name, sources in pairs(CARD_GUTTER_SOURCES) do
        local rail_highlight = vim.api.nvim_get_hl(0, { name = sources.rail, link = false })
        local card_highlight = vim.api.nvim_get_hl(0, { name = sources.card, link = false })
        vim.api.nvim_set_hl(0, group_name, M.create_gutter_highlight_from_rail_and_card(rail_highlight, card_highlight))
    end
    for group_name, source in pairs(CARD_LINE_SOURCES) do
        local card_highlight = vim.api.nvim_get_hl(0, { name = source, link = false })
        vim.api.nvim_set_hl(0, group_name, M.create_card_line_highlight_from_card(card_highlight))
    end
end

return M
