local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local ava_review = require("ava-review")
local highlights = require("ava-review.highlights")
local card_highlights = require("ava-review.highlights.cards")

local function rgb_to_luminance(rgb)
    local red = math.floor(rgb / 0x10000) % 256
    local green = math.floor(rgb / 0x100) % 256
    local blue = rgb % 256
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue
end

-- rgb_to_cterm256: xterm-256 cube and greyscale quantization endpoints.
assert(highlights.rgb_to_cterm256(0x000000) == 16, "black maps to 16")
assert(highlights.rgb_to_cterm256(0xffffff) == 231, "white maps to 231")
assert(highlights.rgb_to_cterm256(0x00ff00) == 46, "pure green maps to 46")
assert(highlights.rgb_to_cterm256(0xff0000) == 196, "pure red maps to 196")
assert(highlights.rgb_to_cterm256(0x0000ff) == 21, "pure blue maps to 21")
local grey_index = highlights.rgb_to_cterm256(0x808080)
assert(grey_index == 244 or grey_index == 102, "mid-grey maps to neutral xterm-256 index")

-- blend_rgb: endpoints, midpoint, and clamping.
assert(highlights.blend_rgb(0x282c34, 0x3fb950, 0) == 0x282c34, "alpha 0 returns base")
assert(highlights.blend_rgb(0x282c34, 0x3fb950, 1) == 0x3fb950, "alpha 1 returns tint")
assert(highlights.blend_rgb(0x000000, 0xffffff, 0.5) == 0x808080, "midpoint rounds half up")
assert(highlights.blend_rgb(0x000000, 0xffffff, -0.5) == 0x000000, "clamps lower bound to 0")
assert(highlights.blend_rgb(0x000000, 0xffffff, 1.5) == 0xffffff, "clamps upper bound to 255")

-- is_dark_background: luminance threshold and bg_option fallback.
assert(highlights.is_dark_background(0x282c34, "light") == true, "dark RGB overrides light bg_option")
assert(highlights.is_dark_background(0xfafafa, "dark") == false, "light RGB overrides dark bg_option")
assert(highlights.is_dark_background(nil, "dark") == true, "nil RGB uses dark bg_option")
assert(highlights.is_dark_background(nil, "light") == false, "nil RGB uses light bg_option")
assert(highlights.is_dark_background(nil, nil) == true, "nil RGB defaults to dark")

-- create_diff_highlights: dark theme with explicit Normal.bg (onedark).
local onedark_background = 0x282c34
local solid_bright_green = 0x98c379
local dark_groups = highlights.create_diff_highlights(onedark_background, "dark")
for _, group_name in ipairs({ "AvaReviewDiffAdd", "AvaReviewDiffAddText", "AvaReviewDiffDelete", "AvaReviewDiffDeleteText" }) do
    local spec = dark_groups[group_name]
    assert(type(spec) == "table", group_name .. " spec exists")
    assert(type(spec.bg) == "number", group_name .. " has numeric bg")
    assert(spec.fg == nil, group_name .. " must not set fg")
end
assert(dark_groups.AvaReviewDiffAdd.bg == highlights.blend_rgb(onedark_background, 0x3fb950, 0.24), "dark AvaReviewDiffAdd blend")
assert(dark_groups.AvaReviewDiffAdd.ctermbg == 22, "dark AvaReviewDiffAdd ctermbg is dark green 22")
assert(dark_groups.AvaReviewDiffAddText.bg == highlights.blend_rgb(onedark_background, 0x3fb950, 0.38), "dark AvaReviewDiffAddText blend")
assert(dark_groups.AvaReviewDiffAddText.ctermbg == 28, "dark AvaReviewDiffAddText ctermbg is green 28")
assert(dark_groups.AvaReviewDiffDelete.bg == highlights.blend_rgb(onedark_background, 0xf85149, 0.24), "dark AvaReviewDiffDelete blend")
assert(dark_groups.AvaReviewDiffDelete.ctermbg == 52, "dark AvaReviewDiffDelete ctermbg is dark red 52")
assert(dark_groups.AvaReviewDiffDeleteText.bg == highlights.blend_rgb(onedark_background, 0xf85149, 0.38), "dark AvaReviewDiffDeleteText blend")
assert(dark_groups.AvaReviewDiffDeleteText.ctermbg == 88, "dark AvaReviewDiffDeleteText ctermbg is red 88")
local add_contrast = math.abs(rgb_to_luminance(dark_groups.AvaReviewDiffAdd.bg) - rgb_to_luminance(onedark_background))
local solid_contrast = math.abs(rgb_to_luminance(solid_bright_green) - rgb_to_luminance(onedark_background))
assert(add_contrast < solid_contrast * 0.25, "soft diff tint has much lower contrast than solid bright green")

-- create_diff_highlights: dark transparent fallback.
local dark_fallback = highlights.create_diff_highlights(nil, "dark")
assert(dark_fallback.AvaReviewDiffAdd.bg == 0x274932 and dark_fallback.AvaReviewDiffAdd.fg == nil, "dark fallback AvaReviewDiffAdd")
assert(dark_fallback.AvaReviewDiffAddText.bg == 0x2c5d37 and dark_fallback.AvaReviewDiffAddText.fg == nil, "dark fallback AvaReviewDiffAddText")
assert(dark_fallback.AvaReviewDiffDelete.bg == 0x542b2d and dark_fallback.AvaReviewDiffDelete.fg == nil, "dark fallback AvaReviewDiffDelete")
assert(dark_fallback.AvaReviewDiffDeleteText.bg == 0x723232 and dark_fallback.AvaReviewDiffDeleteText.fg == nil, "dark fallback AvaReviewDiffDeleteText")

-- create_diff_highlights: light theme with explicit Normal.bg and nil fallback.
local light_background = 0xfafafa
local light_groups = highlights.create_diff_highlights(light_background, "light")
assert(light_groups.AvaReviewDiffAdd.bg == highlights.blend_rgb(light_background, 0x2ea043, 0.24), "light AvaReviewDiffAdd blend")
assert(light_groups.AvaReviewDiffAddText.bg == highlights.blend_rgb(light_background, 0x2ea043, 0.38), "light AvaReviewDiffAddText blend")
assert(light_groups.AvaReviewDiffDelete.bg == highlights.blend_rgb(light_background, 0xcf222e, 0.22), "light AvaReviewDiffDelete blend")
assert(light_groups.AvaReviewDiffDeleteText.bg == highlights.blend_rgb(light_background, 0xcf222e, 0.34), "light AvaReviewDiffDeleteText blend")
assert(light_groups.AvaReviewDiffAdd.fg == nil and light_groups.AvaReviewDiffDelete.fg == nil, "light groups set no fg")

local light_fallback = highlights.create_diff_highlights(nil, "light")
assert(light_fallback.AvaReviewDiffAdd.bg == 0xcde8d2 and light_fallback.AvaReviewDiffAdd.fg == nil, "light fallback AvaReviewDiffAdd")
assert(light_fallback.AvaReviewDiffAddText.bg == 0xb0dbb8 and light_fallback.AvaReviewDiffAddText.fg == nil, "light fallback AvaReviewDiffAddText")
assert(light_fallback.AvaReviewDiffDelete.bg == 0xf4ced1 and light_fallback.AvaReviewDiffDelete.fg == nil, "light fallback AvaReviewDiffDelete")
assert(light_fallback.AvaReviewDiffDeleteText.bg == 0xefb4b8 and light_fallback.AvaReviewDiffDeleteText.fg == nil, "light fallback AvaReviewDiffDeleteText")

-- define_highlights in headless Neovim with onedark Normal colors.
vim.o.background = "dark"
vim.api.nvim_set_hl(0, "Normal", { bg = onedark_background, fg = 0xabb2bf })
ava_review.define_highlights()

for _, group_name in ipairs({ "AvaReviewDiffAdd", "AvaReviewDiffAddText", "AvaReviewDiffDelete", "AvaReviewDiffDeleteText" }) do
    local raw_highlight = vim.api.nvim_get_hl(0, { name = group_name, link = true })
    assert(raw_highlight.link == nil, group_name .. " is not linked to DiffAdd/DiffText/DiffDelete")
    assert(raw_highlight.fg == nil and raw_highlight.ctermfg == nil, group_name .. " leaves fg and ctermfg unset so syntax colors show through")
    assert(raw_highlight.bg == dark_groups[group_name].bg, group_name .. " bg matches blended dark tint")
    assert(raw_highlight.ctermbg == dark_groups[group_name].ctermbg, group_name .. " ctermbg matches dark 256-color tint")
end

local title_highlight = vim.api.nvim_get_hl(0, { name = "AvaReviewTitle", link = true })
assert(title_highlight.link == "Title", "semantic AvaReviewTitle remains linked")
local local_thread_highlight = vim.api.nvim_get_hl(0, { name = "AvaReviewThreadLocal", link = true })
assert(local_thread_highlight.link == "DiagnosticHint", "semantic AvaReviewThreadLocal remains linked")

-- ColorScheme autocmd updates AvaReviewDiffAdd when Normal.bg changes.
local autocmds = vim.api.nvim_get_autocmds({ group = "ava-review-highlights", event = "ColorScheme" })
assert(#autocmds == 1, "ava-review-highlights ColorScheme autocmd is registered once")

vim.o.background = "light"
vim.api.nvim_set_hl(0, "Normal", { bg = light_background, fg = 0x24292f })
vim.api.nvim_exec_autocmds("ColorScheme", {})
local updated_add = vim.api.nvim_get_hl(0, { name = "AvaReviewDiffAdd", link = true })
assert(updated_add.bg == light_groups.AvaReviewDiffAdd.bg, "ColorScheme recalculates AvaReviewDiffAdd for new Normal.bg")
assert(updated_add.ctermbg == 194, "ColorScheme switches AvaReviewDiffAdd ctermbg to light green 194")
assert(updated_add.fg == nil and updated_add.ctermfg == nil and updated_add.link == nil, "updated AvaReviewDiffAdd remains background-only")

-- User overrides are preserved across define_highlights calls (both bg and ctermbg).
vim.api.nvim_set_hl(0, "AvaReviewDiffAdd", { bg = 0x112233, ctermbg = 23 })
ava_review.define_highlights()
local custom_add = vim.api.nvim_get_hl(0, { name = "AvaReviewDiffAdd", link = true })
assert(custom_add.bg == 0x112233 and custom_add.ctermbg == 23, "user custom AvaReviewDiffAdd bg and ctermbg are preserved")

-- Comment card groups: semantic links plus derived statuscolumn gutter groups.
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentCard", link = true }).link == "NormalFloat", "AvaReviewCommentCard links to NormalFloat")
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyCard", link = true }).link == "AvaReviewCommentCard", "reply cards share the card background")
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentRail", link = true }).link == "DiagnosticInfo", "root rail links to DiagnosticInfo")
assert(vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyRail", link = true }).link == "DiagnosticOk", "reply rail links to DiagnosticOk")
assert(
    vim.deep_equal(
        card_highlights.create_gutter_highlight_from_rail_and_card(
            { fg = 0x8caaee, ctermfg = 111, bold = true },
            { bg = 0x232634, ctermbg = 235, fg = 0xffffff }
        ),
        { fg = 0x8caaee, ctermfg = 111, bg = 0x232634, ctermbg = 235 }
    ),
    "a gutter group takes only the rail foreground and the card background"
)
vim.api.nvim_set_hl(0, "AvaReviewCommentRail", { fg = 0x8caaee, ctermfg = 111 })
vim.api.nvim_set_hl(0, "AvaReviewCommentCard", { bg = 0x232634, ctermbg = 235 })
vim.api.nvim_set_hl(0, "AvaReviewCommentReplyRail", { fg = 0xa6d189, ctermfg = 150 })
ava_review.define_highlights()
local root_gutter = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentGutter", link = false })
assert(
    root_gutter.fg == 0x8caaee and root_gutter.ctermfg == 111 and root_gutter.bg == 0x232634 and root_gutter.ctermbg == 235,
    vim.inspect(root_gutter)
)
local reply_gutter = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyGutter", link = false })
assert(reply_gutter.fg == 0xa6d189 and reply_gutter.bg == 0x232634, "reply gutter follows the linked card: " .. vim.inspect(reply_gutter))
vim.api.nvim_set_hl(0, "AvaReviewCommentRail", { fg = 0xe78284, ctermfg = 210 })
vim.api.nvim_exec_autocmds("ColorScheme", {})
local refreshed_gutter = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentGutter", link = false })
assert(refreshed_gutter.fg == 0xe78284 and refreshed_gutter.ctermfg == 210, "ColorScheme refreshes the gutter: " .. vim.inspect(refreshed_gutter))

-- Card line groups: a line_hl_group paints its foreground over every character
-- of the line, so card lines use derived background-only groups that keep the
-- header's author, date, and Markdown colors.
assert(
    vim.deep_equal(
        card_highlights.create_card_line_highlight_from_card({ fg = 0xabb2bf, ctermfg = 145, bg = 0x2c323c, ctermbg = 236, bold = true }),
        { bg = 0x2c323c, ctermbg = 236 }
    ),
    "a card line group takes only the card background"
)
vim.api.nvim_set_hl(0, "AvaReviewCommentCard", { fg = 0xabb2bf, ctermfg = 145, bg = 0x2c323c, ctermbg = 236 })
vim.api.nvim_set_hl(0, "AvaReviewCommentReplyCard", { link = "AvaReviewCommentCard" })
ava_review.define_highlights()
local root_card_line = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentCardLine", link = false })
assert(
    root_card_line.fg == nil and root_card_line.ctermfg == nil and root_card_line.bg == 0x2c323c and root_card_line.ctermbg == 236,
    "the root card line group has the card background and no foreground: " .. vim.inspect(root_card_line)
)
local reply_card_line = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyCardLine", link = false })
assert(
    reply_card_line.fg == nil and reply_card_line.bg == 0x2c323c,
    "the reply card line group follows the linked card without its foreground: " .. vim.inspect(reply_card_line)
)
vim.api.nvim_set_hl(0, "AvaReviewCommentReplyCard", { fg = 0xffffff, bg = 0x31353f })
vim.api.nvim_exec_autocmds("ColorScheme", {})
local refreshed_reply_line = vim.api.nvim_get_hl(0, { name = "AvaReviewCommentReplyCardLine", link = false })
assert(
    refreshed_reply_line.fg == nil and refreshed_reply_line.bg == 0x31353f,
    "ColorScheme refreshes the card line groups: " .. vim.inspect(refreshed_reply_line)
)

print("highlights_spec: ok")
