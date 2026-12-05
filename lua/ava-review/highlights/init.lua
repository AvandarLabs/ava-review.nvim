-- Highlight group definitions for Ava Review: semantic UI links, soft background-only
-- diff tints blended from the active colorscheme's Normal.bg, lazy OKLCH
-- contrast-adjusted foreground companion groups, and the conversation card
-- gutter and card line groups derived from the card and rail groups
-- (`cards.lua`).
local cards = require("ava-review.highlights.cards")
local contrast = require("ava-review.highlights.contrast")

local M = {}

local SEMANTIC_LINKS = {
    AvaReviewTitle = "Title",
    AvaReviewMuted = "Comment",
    AvaReviewViewed = "DiagnosticOk",
    AvaReviewDismissed = "DiagnosticWarn",
    AvaReviewModified = "Special",
    AvaReviewAdded = "Added",
    AvaReviewRemoved = "Removed",
    AvaReviewError = "DiagnosticError",
    AvaReviewDiffFiller = "NonText",
    AvaReviewHunk = "Special",
    AvaReviewFileHeader = "Title",
    AvaReviewThreadPublished = "DiagnosticInfo",
    AvaReviewThreadDraft = "DiagnosticWarn",
    AvaReviewThreadLocal = "DiagnosticHint",
    AvaReviewThreadFailed = "DiagnosticError",
    AvaReviewThreadResolved = "Comment",
    AvaReviewReactionActive = "DiagnosticOk",
    AvaReviewAuthor = "Identifier",
    AvaReviewCommentCard = "NormalFloat",
    AvaReviewCommentReplyCard = "AvaReviewCommentCard",
    AvaReviewCommentRail = "DiagnosticInfo",
    AvaReviewCommentReplyRail = "DiagnosticOk",
    AvaReviewNotifyErrorBorder = "DiagnosticError",
    AvaReviewNotifyErrorTitle = "DiagnosticError",
    AvaReviewNotifySuccessBorder = "DiagnosticOk",
    AvaReviewNotifySuccessTitle = "DiagnosticOk",
    AvaReviewNotifyInfoBorder = "DiagnosticInfo",
    AvaReviewNotifyInfoTitle = "DiagnosticInfo",
    AvaReviewNotifyWarnBorder = "DiagnosticWarn",
    AvaReviewNotifyWarnTitle = "DiagnosticWarn",
    AvaReviewNotifyProgressBorder = "DiagnosticInfo",
    AvaReviewNotifyProgressTitle = "DiagnosticInfo",
}

local DARK_TINTS = {
    add = 0x3fb950,
    delete = 0xf85149,
    add_alpha = 0.24,
    add_text_alpha = 0.38,
    delete_alpha = 0.24,
    delete_text_alpha = 0.38,
}

local LIGHT_TINTS = {
    add = 0x2ea043,
    delete = 0xcf222e,
    add_alpha = 0.24,
    add_text_alpha = 0.38,
    delete_alpha = 0.22,
    delete_text_alpha = 0.34,
}

local DARK_FALLBACK_DIFF_HIGHLIGHTS = {
    AvaReviewDiffAdd = { bg = 0x274932, ctermbg = 22 },
    AvaReviewDiffAddText = { bg = 0x2c5d37, ctermbg = 28 },
    AvaReviewDiffDelete = { bg = 0x542b2d, ctermbg = 52 },
    AvaReviewDiffDeleteText = { bg = 0x723232, ctermbg = 88 },
}

local LIGHT_FALLBACK_DIFF_HIGHLIGHTS = {
    AvaReviewDiffAdd = { bg = 0xcde8d2, ctermbg = 194 },
    AvaReviewDiffAddText = { bg = 0xb0dbb8, ctermbg = 157 },
    AvaReviewDiffDelete = { bg = 0xf4ced1, ctermbg = 224 },
    AvaReviewDiffDeleteText = { bg = 0xefb4b8, ctermbg = 217 },
}

local DARK_CTERM_BACKGROUNDS = {
    AvaReviewDiffAdd = 22,
    AvaReviewDiffAddText = 28,
    AvaReviewDiffDelete = 52,
    AvaReviewDiffDeleteText = 88,
}

local LIGHT_CTERM_BACKGROUNDS = {
    AvaReviewDiffAdd = 194,
    AvaReviewDiffAddText = 157,
    AvaReviewDiffDelete = 224,
    AvaReviewDiffDeleteText = 217,
}

local XTERM_CUBE_LEVELS = { 0, 95, 135, 175, 215, 255 }

local CONTRAST_PREFIX = {
    add = "AvaReviewDiffAddFg_",
    delete = "AvaReviewDiffDeleteFg_",
}

local KIND_TO_DIFF_GROUP = {
    add = "AvaReviewDiffAdd",
    delete = "AvaReviewDiffDelete",
}

local PRESERVED_STYLE_ATTRIBUTES = {
    "bold",
    "italic",
    "underline",
    "undercurl",
    "underdouble",
    "underdotted",
    "underdashed",
    "strikethrough",
    "sp",
    "blend",
    "standout",
    "nocombine",
}

local last_applied_diff_backgrounds = {}
local contrast_cache = {}
local registered_derived = {}

local function rgb_to_channels(rgb)
    local red = math.floor(rgb / 0x10000) % 256
    local green = math.floor(rgb / 0x100) % 256
    local blue = rgb % 256
    return red, green, blue
end

local function clamp_channel(channel_value)
    return math.max(0, math.min(255, channel_value))
end

local function nearest_cube_index(channel)
    local best_index, best_distance = 0, math.huge
    for index = 1, 6 do
        local distance = math.abs(channel - XTERM_CUBE_LEVELS[index])
        if distance < best_distance then
            best_index, best_distance = index - 1, distance
        end
    end
    return best_index
end

--- Maps a 24-bit sRGB integer to the nearest xterm-256 palette index (16..255)
--- across the 6x6x6 color cube and 24-step greyscale ramp for 256-color
--- terminals running without `termguicolors`.
function M.rgb_to_cterm256(rgb)
    local red, green, blue = rgb_to_channels(rgb)
    local cube_red_index = nearest_cube_index(red)
    local cube_green_index = nearest_cube_index(green)
    local cube_blue_index = nearest_cube_index(blue)
    local cube_red = XTERM_CUBE_LEVELS[cube_red_index + 1]
    local cube_green = XTERM_CUBE_LEVELS[cube_green_index + 1]
    local cube_blue = XTERM_CUBE_LEVELS[cube_blue_index + 1]
    local cube_distance = (red - cube_red) ^ 2 + (green - cube_green) ^ 2 + (blue - cube_blue) ^ 2
    local cube_code = 16 + 36 * cube_red_index + 6 * cube_green_index + cube_blue_index

    local average = (red + green + blue) / 3
    local grey_step = math.max(0, math.min(23, math.floor((average - 8) / 10 + 0.5)))
    local grey_level = 8 + 10 * grey_step
    local grey_distance = (red - grey_level) ^ 2 + (green - grey_level) ^ 2 + (blue - grey_level) ^ 2
    return grey_distance < cube_distance and (232 + grey_step) or cube_code
end

--- Blends 24-bit `base_rgb` toward `tint_rgb` by `alpha`, returning a 24-bit RGB
--- integer with each channel rounded and clamped to `[0, 255]`. Used to compute
--- subtle diff background tints against the active colorscheme.
function M.blend_rgb(base_rgb, tint_rgb, alpha)
    local base_red, base_green, base_blue = rgb_to_channels(base_rgb)
    local tint_red, tint_green, tint_blue = rgb_to_channels(tint_rgb)
    local base_weight = 1 - alpha
    local red = clamp_channel(math.floor(base_red * base_weight + tint_red * alpha + 0.5))
    local green = clamp_channel(math.floor(base_green * base_weight + tint_green * alpha + 0.5))
    local blue = clamp_channel(math.floor(base_blue * base_weight + tint_blue * alpha + 0.5))
    return red * 0x10000 + green * 0x100 + blue
end

--- Returns whether the active background should be treated as dark so diff
--- tints pick dark- or light-theme palettes, using `normal_background` luminance
--- when available and falling back to `background_option` (`vim.o.background`).
function M.is_dark_background(normal_background, background_option)
    if type(normal_background) == "number" then
        local red, green, blue = rgb_to_channels(normal_background)
        return (0.2126 * red + 0.7152 * green + 0.0722 * blue) < 128
    end
    return background_option ~= "light"
end

--- Creates background-only diff highlight specs (with no `fg`) blended onto
--- `normal_background`, falling back to dark or light presets when
--- `normal_background` is nil so syntax foreground colors remain legible.
function M.create_diff_highlights(normal_background, background_option)
    local is_dark = M.is_dark_background(normal_background, background_option)
    if type(normal_background) ~= "number" then
        return vim.deepcopy(is_dark and DARK_FALLBACK_DIFF_HIGHLIGHTS or LIGHT_FALLBACK_DIFF_HIGHLIGHTS)
    end
    local tints = is_dark and DARK_TINTS or LIGHT_TINTS
    local cterm_backgrounds = is_dark and DARK_CTERM_BACKGROUNDS or LIGHT_CTERM_BACKGROUNDS
    return {
        AvaReviewDiffAdd = {
            bg = M.blend_rgb(normal_background, tints.add, tints.add_alpha),
            ctermbg = cterm_backgrounds.AvaReviewDiffAdd,
        },
        AvaReviewDiffAddText = {
            bg = M.blend_rgb(normal_background, tints.add, tints.add_text_alpha),
            ctermbg = cterm_backgrounds.AvaReviewDiffAddText,
        },
        AvaReviewDiffDelete = {
            bg = M.blend_rgb(normal_background, tints.delete, tints.delete_alpha),
            ctermbg = cterm_backgrounds.AvaReviewDiffDelete,
        },
        AvaReviewDiffDeleteText = {
            bg = M.blend_rgb(normal_background, tints.delete, tints.delete_text_alpha),
            ctermbg = cterm_backgrounds.AvaReviewDiffDeleteText,
        },
    }
end

--- Builds an injective, Neovim-safe companion highlight group name for
--- `source_group` under diff `kind` (`"add"` or `"delete"`).
function M.build_contrast_group_name(source_group, kind)
    local prefix = CONTRAST_PREFIX[kind]
    if not prefix or type(source_group) ~= "string" or source_group == "" then
        return nil
    end
    local encoded = source_group:gsub("([^%w])", function(character)
        return ("_%02x"):format(character:byte())
    end)
    return prefix .. encoded
end

local function get_active_diff_background(kind, normal_background)
    local diff_group = KIND_TO_DIFF_GROUP[kind]
    local active_diff = vim.api.nvim_get_hl(0, { name = diff_group, link = false })
    if type(active_diff.bg) == "number" then
        return active_diff.bg
    end
    local fallback = M.create_diff_highlights(normal_background, vim.o.background)
    return fallback[diff_group].bg
end

local function create_theme_context()
    local normal_highlight = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local add_background = get_active_diff_background("add", normal_highlight.bg)
    local delete_background = get_active_diff_background("delete", normal_highlight.bg)
    return {
        normal_background = normal_highlight.bg,
        diff_background = { add = add_background, delete = delete_background },
        is_dark = {
            add = M.is_dark_background(add_background, vim.o.background),
            delete = M.is_dark_background(delete_background, vim.o.background),
        },
    }
end

local function apply_contrast_highlight(source_group, kind, derived_name, theme_context)
    local source_highlight = vim.api.nvim_get_hl(0, { name = source_group, link = false })
    if type(source_highlight.fg) ~= "number" or source_highlight.reverse == true then
        return false
    end
    local context = theme_context or create_theme_context()
    local adjusted_foreground = contrast.adjust_foreground_for_diff_background(
        source_highlight.fg,
        context.normal_background,
        context.diff_background[kind],
        context.is_dark[kind]
    )
    local spec = {
        fg = adjusted_foreground,
        ctermfg = M.rgb_to_cterm256(adjusted_foreground),
    }
    for _, attribute in ipairs(PRESERVED_STYLE_ATTRIBUTES) do
        if source_highlight[attribute] ~= nil then
            spec[attribute] = source_highlight[attribute]
        end
    end
    vim.api.nvim_set_hl(0, derived_name, spec)
    return true
end

--- Returns the lazily derived contrast-adjusted highlight group for
--- `source_group` on diff `kind` (`"add"` or `"delete"`), or `source_group`
--- unchanged when the source group has no numeric `fg` or sets `reverse = true`.
function M.get_contrast_group(source_group, kind)
    local derived_name = M.build_contrast_group_name(source_group, kind)
    if not derived_name then
        return source_group
    end
    local cached = contrast_cache[derived_name]
    if cached ~= nil then
        return cached or source_group
    end
    if apply_contrast_highlight(source_group, kind, derived_name, nil) then
        contrast_cache[derived_name] = derived_name
        registered_derived[derived_name] = { source = source_group, kind = kind }
        return derived_name
    end
    contrast_cache[derived_name] = false
    return source_group
end

--- Clears cached contrast-adjusted highlight lookups so subsequent
--- `get_contrast_group` calls recompute groups from scratch, for example to
--- isolate highlight state between tests.
function M.reset_contrast_cache()
    contrast_cache = {}
    registered_derived = {}
end

local function refresh_contrast_highlights()
    contrast_cache = {}
    if next(registered_derived) == nil then
        return
    end
    local theme_context = create_theme_context()
    for derived_name, entry in pairs(registered_derived) do
        if apply_contrast_highlight(entry.source, entry.kind, derived_name, theme_context) then
            contrast_cache[derived_name] = derived_name
        else
            vim.api.nvim_set_hl(0, derived_name, { link = entry.source })
            contrast_cache[derived_name] = false
        end
    end
end

local function is_matching_diff_background_highlight(highlight, expected)
    return highlight.link == nil
        and highlight.fg == nil
        and highlight.ctermfg == nil
        and highlight.bg == expected.bg
        and highlight.ctermbg == expected.ctermbg
end

local function should_update_diff_highlight(group_name)
    local previous_background = last_applied_diff_backgrounds[group_name]
    if previous_background == nil then
        return false
    end
    local existing_highlight = vim.api.nvim_get_hl(0, { name = group_name, link = true })
    return is_matching_diff_background_highlight(existing_highlight, previous_background)
end

local function apply_diff_highlights()
    local normal_highlight = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local diff_highlights = M.create_diff_highlights(normal_highlight.bg, vim.o.background)
    for group_name, spec in pairs(diff_highlights) do
        local is_managed = should_update_diff_highlight(group_name)
        vim.api.nvim_set_hl(0, group_name, { bg = spec.bg, ctermbg = spec.ctermbg, default = not is_managed })
        local applied_highlight = vim.api.nvim_get_hl(0, { name = group_name, link = true })
        if is_matching_diff_background_highlight(applied_highlight, spec) then
            last_applied_diff_backgrounds[group_name] = { bg = spec.bg, ctermbg = spec.ctermbg }
        else
            last_applied_diff_backgrounds[group_name] = nil
        end
    end
    refresh_contrast_highlights()
end

--- Defines ava_review's semantic highlight links, soft background-only diff tints, and
--- refreshes any derived contrast foreground groups whenever the colorscheme changes.
function M.define_highlights()
    for group_name, target in pairs(SEMANTIC_LINKS) do
        vim.api.nvim_set_hl(0, group_name, { link = target, default = true })
    end
    cards.apply_card_highlights()
    apply_diff_highlights()
    local group = vim.api.nvim_create_augroup("ava-review-highlights", { clear = true })
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = group,
        callback = function()
            M.define_highlights()
        end,
    })
end

return M
