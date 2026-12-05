local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local contrast = require("ava-review.highlights.contrast")

local function rgb_to_channels(rgb)
    return math.floor(rgb / 0x10000) % 256, math.floor(rgb / 0x100) % 256, rgb % 256
end

local function angular_difference_degrees(hue_a, hue_b)
    local delta = math.abs(hue_a - hue_b) % (2 * math.pi)
    if delta > math.pi then
        delta = 2 * math.pi - delta
    end
    return math.deg(delta)
end

-- WCAG luminance and contrast ratio endpoints.
assert(contrast.relative_luminance(0x000000) == 0, "black luminance is 0")
assert(math.abs(contrast.relative_luminance(0xffffff) - 1) < 1e-6, "white luminance is 1")
assert(math.abs(contrast.contrast_ratio(0x000000, 0xffffff) - 21.0) < 0.01, "black/white ratio is 21:1")
assert(math.abs(contrast.contrast_ratio(0xffffff, 0x000000) - 21.0) < 0.01, "contrast ratio is symmetric")

-- OKLCH round-trip accuracy across dark, light, saturated, and neutral samples.
for _, sample_rgb in ipairs({ 0x000000, 0xffffff, 0x282c34, 0x98c379, 0xe06c75, 0x61afef, 0xc678dd, 0x116329 }) do
    local lightness, chroma, hue = contrast.rgb_to_oklch(sample_rgb)
    local round_tripped = contrast.oklch_to_rgb_clamped(lightness, chroma, hue)
    local sample_red, sample_green, sample_blue = rgb_to_channels(sample_rgb)
    local result_red, result_green, result_blue = rgb_to_channels(round_tripped)
    assert(
        math.abs(sample_red - result_red) <= 1
            and math.abs(sample_green - result_green) <= 1
            and math.abs(sample_blue - result_blue) <= 1,
        ("OKLCH round-trip drift for #%06x -> #%06x"):format(sample_rgb, round_tripped)
    )
end

-- Dark theme (onedark) contrast lifting, hue lock, chroma retention, and same-hue guard.
local onedark_background = 0x282c34
local dark_add_background = 0x2d4e3b
local dark_delete_background = 0x5a3539
local dark_tokens = {
    { name = "Normal", rgb = 0xabb2bf, is_chromatic = false },
    { name = "Comment", rgb = 0x5c6370, is_chromatic = false },
    { name = "String", rgb = 0x98c379, is_chromatic = true },
    { name = "Error", rgb = 0xe06c75, is_chromatic = true },
    { name = "Keyword", rgb = 0xc678dd, is_chromatic = true },
    { name = "Func", rgb = 0x61afef, is_chromatic = true },
}

for _, token in ipairs(dark_tokens) do
    local foreground_lightness, _, foreground_hue = contrast.rgb_to_oklch(token.rgb)
    for label, diff_background in pairs({ add = dark_add_background, delete = dark_delete_background }) do
        local adjusted = contrast.adjust_foreground_for_diff_background(token.rgb, onedark_background, diff_background, true)
        local original_ratio = contrast.contrast_ratio(token.rgb, diff_background)
        local adjusted_ratio = contrast.contrast_ratio(adjusted, diff_background)
        assert(adjusted_ratio > original_ratio, ("%s contrast must increase on %s"):format(token.name, label))
        local adjusted_lightness, adjusted_chroma, adjusted_hue = contrast.rgb_to_oklch(adjusted)
        assert(adjusted_lightness > foreground_lightness, ("%s must lighten on dark %s"):format(token.name, label))
        if token.is_chromatic then
            assert(angular_difference_degrees(foreground_hue, adjusted_hue) < 2.0, ("%s hue drifted on %s"):format(token.name, label))
            assert(adjusted_chroma > 0.05, ("%s lost chroma on %s"):format(token.name, label))
        end
    end
end

-- White and near-white foregrounds on dark themes never lose contrast.
for _, bright_foreground in ipairs({ 0xffffff, 0xf8f8f2 }) do
    for _, diff_background in ipairs({ dark_add_background, dark_delete_background }) do
        local adjusted = contrast.adjust_foreground_for_diff_background(bright_foreground, onedark_background, diff_background, true)
        assert(
            contrast.contrast_ratio(adjusted, diff_background) >= contrast.contrast_ratio(bright_foreground, diff_background) - 1e-6,
            ("bright dark-theme fg #%06x must not lose contrast -> #%06x"):format(bright_foreground, adjusted)
        )
    end
end

local dark_comment_add = contrast.adjust_foreground_for_diff_background(0x5c6370, onedark_background, dark_add_background, true)
local dark_normal_add = contrast.adjust_foreground_for_diff_background(0xabb2bf, onedark_background, dark_add_background, true)
assert(contrast.contrast_ratio(dark_comment_add, dark_add_background) > 3.5, "dim comment lifts above 3.5:1 on dark add")
assert(
    contrast.relative_luminance(dark_comment_add) < contrast.relative_luminance(dark_normal_add),
    "comment stays quieter than Normal on dark add"
)

local green_on_add = contrast.adjust_foreground_for_diff_background(0x98c379, onedark_background, dark_add_background, true)
local green_on_delete = contrast.adjust_foreground_for_diff_background(0x98c379, onedark_background, dark_delete_background, true)
assert(
    select(1, contrast.rgb_to_oklch(green_on_add)) > select(1, contrast.rgb_to_oklch(green_on_delete)),
    "same-hue green string lifts higher on green add bg than red delete bg"
)

local red_on_add = contrast.adjust_foreground_for_diff_background(0xe06c75, onedark_background, dark_add_background, true)
local red_on_delete = contrast.adjust_foreground_for_diff_background(0xe06c75, onedark_background, dark_delete_background, true)
assert(
    select(1, contrast.rgb_to_oklch(red_on_delete)) > select(1, contrast.rgb_to_oklch(red_on_add)),
    "same-hue red error lifts higher on red delete bg than green add bg"
)

-- Light theme (github-light) darkens tokens to increase contrast and triggers same-hue guard.
local light_background = 0xfafafa
local light_add_background = 0xc9e5cf
local light_delete_background = 0xf4ced1
for _, rgb in ipairs({ 0x24292f, 0x6e7781, 0x116329, 0xcf222e }) do
    local foreground_lightness = select(1, contrast.rgb_to_oklch(rgb))
    for _, diff_background in ipairs({ light_add_background, light_delete_background }) do
        local adjusted = contrast.adjust_foreground_for_diff_background(rgb, light_background, diff_background, false)
        assert(contrast.contrast_ratio(adjusted, diff_background) > contrast.contrast_ratio(rgb, diff_background), "light contrast increases")
        assert(select(1, contrast.rgb_to_oklch(adjusted)) < foreground_lightness, "light theme darkens foreground")
    end
end
-- Black foreground on light themes never loses contrast.
for _, diff_background in ipairs({ light_add_background, light_delete_background }) do
    local adjusted_black = contrast.adjust_foreground_for_diff_background(0x000000, light_background, diff_background, false)
    assert(
        contrast.contrast_ratio(adjusted_black, diff_background) >= contrast.contrast_ratio(0x000000, diff_background) - 1e-6,
        ("black light-theme fg must not lose contrast -> #%06x"):format(adjusted_black)
    )
end

local light_green_add = contrast.adjust_foreground_for_diff_background(0x116329, light_background, light_add_background, false)
local light_green_delete = contrast.adjust_foreground_for_diff_background(0x116329, light_background, light_delete_background, false)
assert(
    select(1, contrast.rgb_to_oklch(light_green_add)) < select(1, contrast.rgb_to_oklch(light_green_delete)),
    "light green string darkens more on light green add bg than red delete bg"
)

-- Nil Normal.bg fallback and extreme background boundaries remain valid 24-bit RGB without NaN.
for _, case in ipairs({
    { 0xabb2bf, nil, dark_add_background, true },
    { 0x24292f, nil, light_add_background, false },
    { 0x808080, 0x000000, 0x000000, true },
    { 0x808080, 0xffffff, 0xffffff, false },
}) do
    local adjusted = contrast.adjust_foreground_for_diff_background(case[1], case[2], case[3], case[4])
    assert(type(adjusted) == "number" and adjusted == adjusted, "adjusted RGB is not NaN")
    assert(adjusted >= 0 and adjusted <= 0xffffff and adjusted == math.floor(adjusted), "valid 24-bit integer RGB")
end

-- Lazy derived highlight cache, style preservation, overrides, and ColorScheme refresh.
local highlights = require("ava-review.highlights")

local dot_name = highlights.build_contrast_group_name("@a.b", "add")
local underscore_name = highlights.build_contrast_group_name("@a_b", "add")
assert(dot_name ~= underscore_name, "derived group names are injective across punctuation")
assert(dot_name:match("^AvaReviewDiffAddFg_[%w_]+$") ~= nil, "add derived group matches AvaReviewDiffAddFg_ prefix")
assert(
    highlights.build_contrast_group_name("@a.b", "delete"):match("^AvaReviewDiffDeleteFg_[%w_]+$") ~= nil,
    "delete derived group matches AvaReviewDiffDeleteFg_ prefix"
)

vim.o.background = "dark"
vim.api.nvim_set_hl(0, "Normal", { bg = onedark_background, fg = 0xabb2bf })
vim.api.nvim_set_hl(0, "@string", { fg = 0x98c379, italic = true, bold = true })
vim.api.nvim_set_hl(0, "TestBgOnly", { bg = 0x334455 })
vim.api.nvim_set_hl(0, "TestReversed", { fg = 0xabb2bf, reverse = true })
vim.api.nvim_set_hl(0, "TestTransient", { fg = 0x61afef })
highlights.define_highlights()

local derived_string_add = highlights.get_contrast_group("@string", "add")
assert(derived_string_add == highlights.build_contrast_group_name("@string", "add"), "derives @string add group")
assert(highlights.get_contrast_group("@string", "add") == derived_string_add, "returns cached derived group")
local derived_spec = vim.api.nvim_get_hl(0, { name = derived_string_add, link = false })
local active_add_background = vim.api.nvim_get_hl(0, { name = "AvaReviewDiffAdd", link = false }).bg
assert(derived_spec.bg == nil and derived_spec.ctermbg == nil, "derived contrast group leaves bg and ctermbg unset")
assert(derived_spec.ctermfg == highlights.rgb_to_cterm256(derived_spec.fg), "derived contrast group sets matching 256-color ctermfg")
assert(derived_spec.italic == true and derived_spec.bold == true, "derived contrast group preserves text styles")
assert(
    contrast.contrast_ratio(derived_spec.fg, active_add_background) > contrast.contrast_ratio(0x98c379, active_add_background),
    "derived @string has higher contrast on active AvaReviewDiffAdd.bg"
)

assert(highlights.get_contrast_group("TestBgOnly", "add") == "TestBgOnly", "skips bg-only groups")
assert(highlights.get_contrast_group("TestReversed", "add") == "TestReversed", "skips reversed groups")

-- Transparent Normal with fg = nil returns "Normal" without error.
vim.api.nvim_set_hl(0, "Normal", { bg = onedark_background })
highlights.define_highlights()
assert(highlights.get_contrast_group("Normal", "add") == "Normal", "transparent Normal.fg returns Normal safely")

-- Custom user override on AvaReviewDiffAdd is respected when computing contrast.
vim.api.nvim_set_hl(0, "Normal", { bg = onedark_background, fg = 0xabb2bf })
vim.api.nvim_set_hl(0, "AvaReviewDiffAdd", { bg = 0x3a6e4c })
highlights.define_highlights()
local custom_derived = highlights.get_contrast_group("TestTransient", "add")
local custom_spec = vim.api.nvim_get_hl(0, { name = custom_derived, link = false })
local expected_custom_foreground = contrast.adjust_foreground_for_diff_background(0x61afef, onedark_background, 0x3a6e4c, true)
assert(custom_spec.fg == expected_custom_foreground, "uses active custom AvaReviewDiffAdd.bg override")

-- ColorScheme refresh updates registered derived groups in place and relinks groups that lose fg.
vim.api.nvim_set_hl(0, "AvaReviewDiffAdd", {})
vim.o.background = "light"
vim.api.nvim_set_hl(0, "Normal", { bg = light_background, fg = 0x24292f })
vim.api.nvim_set_hl(0, "@string", { fg = 0x116329 })
vim.api.nvim_set_hl(0, "TestTransient", { bg = 0xeeeeee })
vim.api.nvim_exec_autocmds("ColorScheme", {})

local refreshed_string = vim.api.nvim_get_hl(0, { name = derived_string_add, link = false })
assert(refreshed_string.bg == nil, "refreshed derived group keeps bg unset")
assert(
    select(1, contrast.rgb_to_oklch(refreshed_string.fg)) < select(1, contrast.rgb_to_oklch(0x116329)),
    "ColorScheme refresh darkens derived @string for light theme"
)
local relinked_transient = vim.api.nvim_get_hl(0, { name = custom_derived, link = true })
assert(relinked_transient.link == "TestTransient", "derived group relinks to source when fg is lost")

-- Subsequent ColorScheme restoring fg recomputes the previously relinked derived group.
vim.api.nvim_set_hl(0, "TestTransient", { fg = 0x0550ae })
vim.api.nvim_exec_autocmds("ColorScheme", {})
local restored_transient_link = vim.api.nvim_get_hl(0, { name = custom_derived, link = true })
local restored_transient = vim.api.nvim_get_hl(0, { name = custom_derived, link = false })
assert(restored_transient_link.link == nil and type(restored_transient.fg) == "number", "recomputes derived group when fg returns")
assert(
    select(1, contrast.rgb_to_oklch(restored_transient.fg)) < select(1, contrast.rgb_to_oklch(0x0550ae)),
    "restored group receives contrast adjustment for active theme"
)

-- increase_contrast no-op guards without options, WCAG floor (min_ratio), and chroma retention.
local dark_selection_background = contrast.brighten_background(0x2c323c, 0.05)
assert(
    contrast.increase_contrast(0x98c379, dark_selection_background, 0) == 0x98c379,
    "zero boost without floor returns original foreground"
)
assert(contrast.increase_contrast(nil, dark_selection_background, 0.30) == nil, "non-numeric foreground returns unchanged")
assert(contrast.increase_contrast(0x98c379, nil, 0.30) == 0x98c379, "non-numeric background returns unchanged")

local selection_options = { min_ratio = 4.5, min_chroma_retention = 0.65 }

-- Low-contrast dark, light, and mid-tone colors all reach the WCAG AA 4.5:1 floor.
local floor_cases = {
    { name = "onedark muted", foreground = 0x5c6370, background = dark_selection_background },
    { name = "kanagawa red", foreground = 0xc34043, background = contrast.brighten_background(0x363646, 0.05) },
    { name = "pure blue on dark", foreground = 0x0000ff, background = dark_selection_background },
    { name = "same as dark background", foreground = dark_selection_background, background = dark_selection_background },
    { name = "mid grey same as background", foreground = 0x808080, background = 0x808080 },
    { name = "catppuccin latte green", foreground = 0x40a02b, background = contrast.brighten_background(0xdce0e8, 0.05) },
    { name = "solarized light green", foreground = 0x859900, background = contrast.brighten_background(0xeee8d5, 0.05) },
    { name = "catppuccin latte muted", foreground = 0x8c8fa1, background = contrast.brighten_background(0xdce0e8, 0.05) },
}
for _, case in ipairs(floor_cases) do
    local boosted_foreground = contrast.increase_contrast(case.foreground, case.background, 0.30, selection_options)
    local ratio = contrast.contrast_ratio(boosted_foreground, case.background)
    assert(
        ratio >= 4.49,
        ("%s must reach WCAG AA 4.5:1, got %.3f (#%06x)"):format(case.name, ratio, boosted_foreground)
    )
end

-- Zero boost with an explicit min_ratio floor still lifts colors below the floor.
local floor_only_foreground = contrast.increase_contrast(0x5c6370, dark_selection_background, 0, { min_ratio = 4.5 })
assert(
    contrast.contrast_ratio(floor_only_foreground, dark_selection_background) >= 4.49,
    "min_ratio lifts below-floor foreground even when boost is zero"
)

-- High-lightness greens gain contrast without bleaching to pure white when min_chroma_retention is set.
local chroma_cases = {
    { name = "nvim default green", foreground = 0xb3f6c0, background = contrast.brighten_background(0x2c2e33, 0.05) },
    { name = "dracula vivid green", foreground = 0x50fa7b, background = contrast.brighten_background(0x44475a, 0.05) },
    { name = "onedark green", foreground = 0x98c379, background = dark_selection_background },
}
for _, case in ipairs(chroma_cases) do
    local _, original_chroma, original_hue = contrast.rgb_to_oklch(case.foreground)
    local boosted_foreground = contrast.increase_contrast(case.foreground, case.background, 0.30, selection_options)
    local _, adjusted_chroma, adjusted_hue = contrast.rgb_to_oklch(boosted_foreground)
    assert(boosted_foreground ~= 0xffffff, case.name .. " must not bleach into pure white")
    assert(
        contrast.contrast_ratio(boosted_foreground, case.background)
            > contrast.contrast_ratio(case.foreground, case.background),
        case.name .. " contrast increases against selection background"
    )
    assert(
        adjusted_chroma >= original_chroma * 0.60,
        ("%s retains chromaticity (%.3f -> %.3f)"):format(case.name, original_chroma, adjusted_chroma)
    )
    assert(angular_difference_degrees(original_hue, adjusted_hue) < 3.0, case.name .. " keeps OKLCH hue locked")
end

-- Achromatic/near-neutral foregrounds are unrestricted by chroma retention and reach crisp white/black.
local nvim_default_normal =
    contrast.increase_contrast(0xe0e2ea, contrast.brighten_background(0x2c2e33, 0.05), 0.30, selection_options)
assert(nvim_default_normal == 0xffffff, "achromatic near-white Normal reaches pure white on dark selection background")
local light_default_normal =
    contrast.increase_contrast(0x14161b, contrast.brighten_background(0xc4c6cd, 0.05), 0.30, selection_options)
assert(light_default_normal == 0x000000, "achromatic near-black Normal reaches pure black on light selection background")
assert(
    contrast.increase_contrast(0xffffff, dark_selection_background, 0.30, selection_options) == 0xffffff,
    "pure white stays white"
)
assert(
    contrast.increase_contrast(0x000000, contrast.brighten_background(0xeaeef2, 0.05), 0.30, selection_options)
        == 0x000000,
    "pure black stays black"
)

print("highlights_contrast_spec: ok")
