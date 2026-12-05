-- Sidebar cursor row: brighter background, per-fragment OKLab contrast, and
-- full file/dir names that spill past the panel instead of wrapping.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local contrast = require("ava-review.highlights.contrast")
local panel_cursor = require("ava-review.views.panel_cursor")

local function angular_difference_degrees(hue_a, hue_b)
    local delta = math.abs(hue_a - hue_b) % (2 * math.pi)
    if delta > math.pi then
        delta = 2 * math.pi - delta
    end
    return math.deg(delta)
end

-- Brighten the row background by 5% of the remaining OKLab lightness toward white
-- so the active row stays distinguishable without washing out text contrast.
local cursorline_background = 0x2c323c
local before_lightness, before_chroma, before_hue = contrast.rgb_to_oklch(cursorline_background)
local bright_background = contrast.brighten_background(cursorline_background, 0.05)
local ten_percent_bright_background = contrast.brighten_background(cursorline_background, 0.10)
local after_lightness, after_chroma, after_hue = contrast.rgb_to_oklch(bright_background)
assert(type(bright_background) == "number", "brighten_background returns an rgb integer")
assert(math.abs(after_lightness - (before_lightness + 0.05 * (1 - before_lightness))) < 0.02, "background lightness moves 5% toward white")
assert(after_lightness > before_lightness, "brightened background is lighter than CursorLine")
assert(
    after_lightness < select(1, contrast.rgb_to_oklch(ten_percent_bright_background)),
    "5% brightened background stays dimmer than a 10% brighten"
)
assert(after_chroma < 0.02 or angular_difference_degrees(before_hue, after_hue) < 8, "background hue stays locked")
assert(contrast.brighten_background(cursorline_background, 0) == cursorline_background, "zero brighten returns the original color")

-- Each fragment's contrast against the highlighted background rises by 10%.
local samples = {
    { name = "added", rgb = 0x98c379 },
    { name = "removed", rgb = 0xe06c75 },
    { name = "muted", rgb = 0x5c6370 },
    { name = "filename", rgb = 0xabb2bf },
}
local adjusted_by_name = {}
for _, sample in ipairs(samples) do
    local adjusted = contrast.increase_contrast(sample.rgb, bright_background, 0.10)
    adjusted_by_name[sample.name] = adjusted
    local before_ratio = contrast.contrast_ratio(sample.rgb, bright_background)
    local after_ratio = contrast.contrast_ratio(adjusted, bright_background)
    local target_ratio = math.min(21, before_ratio * 1.10)
    assert(after_ratio + 1e-3 >= before_ratio, sample.name .. " contrast does not drop")
    local lightness = select(1, contrast.rgb_to_oklch(adjusted))
    local has_reached_target = after_ratio + 0.08 >= target_ratio
    local is_at_extreme = lightness <= 0.02 or lightness >= 0.98
    assert(has_reached_target or is_at_extreme, ("%s contrast %.3f -> %.3f, target %.3f"):format(sample.name, before_ratio, after_ratio, target_ratio))
    local _, chroma, hue = contrast.rgb_to_oklch(adjusted)
    local _, _, source_hue = contrast.rgb_to_oklch(sample.rgb)
    if chroma > 0.02 and select(2, contrast.rgb_to_oklch(sample.rgb)) > 0.02 then
        assert(angular_difference_degrees(source_hue, hue) < 8, sample.name .. " keeps its OKLab hue")
    end
end
assert(adjusted_by_name.added ~= adjusted_by_name.removed, "added and removed shift differently")
assert(adjusted_by_name.removed ~= adjusted_by_name.muted, "removed and muted shift differently")
assert(adjusted_by_name.muted ~= adjusted_by_name.filename, "muted and filename shift differently")
assert(contrast.increase_contrast(0x98c379, bright_background, 0) == 0x98c379, "zero contrast boost returns the original color")

local other_background = 0xd0d4dc
assert(
    contrast.increase_contrast(0x98c379, bright_background, 0.10) ~= contrast.increase_contrast(0x98c379, other_background, 0.10),
    "the same green is adjusted against the background it sits on"
)

-- Unhighlighted gaps keep the default group, and a later span wins overlaps.
local line = "ab+cd-ef"
local fragments = panel_cursor.build_line_fragments(line, {
    { col_start = 2, col_end = 3, group = "AvaReviewAdded" },
    { col_start = 5, col_end = 6, group = "AvaReviewRemoved" },
    { col_start = 2, col_end = 3, group = "AvaReviewOverlap" },
}, "Normal")
local function fragment_text(group)
    local parts = {}
    for _, fragment in ipairs(fragments) do
        if fragment.group == group then
            parts[#parts + 1] = line:sub(fragment.col_start + 1, fragment.col_end)
        end
    end
    return table.concat(parts)
end
assert(fragment_text("Normal") == "abcdef", "gaps stay in the default group")
assert(fragment_text("AvaReviewRemoved") == "-", "removed span is its own fragment")
assert(fragment_text("AvaReviewAdded") == "", "an earlier span does not keep an overlapped cell")
assert(fragment_text("AvaReviewOverlap") == "+", "the later span wins the overlapped cell")

local colored = panel_cursor.adjust_fragment_foregrounds(fragments, {
    Normal = 0xabb2bf,
    AvaReviewRemoved = 0xe06c75,
    AvaReviewOverlap = 0x98c379,
}, bright_background)
local foreground_by_group = {}
for _, fragment in ipairs(colored) do
    if fragment.group ~= "Normal" or fragment.fg ~= nil then
        foreground_by_group[fragment.group] = fragment.fg
    end
end
assert(foreground_by_group.AvaReviewOverlap ~= foreground_by_group.AvaReviewRemoved, "fragment foregrounds stay distinct")
assert(
    contrast.contrast_ratio(foreground_by_group.AvaReviewOverlap, bright_background) > contrast.contrast_ratio(0x98c379, bright_background),
    "added fragment contrast rises against the highlighted background"
)

-- Dark-theme sidebar fragments (Normal, green Viewed/Added, red, muted) exceed
-- a flat 10% boost over a 10%-brightened row and meet WCAG AA without bleaching
-- bright green into pure white.
local dark_palette = {
    Normal = 0xabb2bf,
    AvaReviewViewed = 0x98c379,
    AvaReviewAdded = 0xb3f6c0,
    AvaReviewRemoved = 0xe06c75,
    AvaReviewMuted = 0x5c6370,
}
local dark_fragments = {
    { group = "Normal", col_start = 0, col_end = 4, text = "file" },
    { group = "AvaReviewViewed", col_start = 4, col_end = 5, text = "v" },
    { group = "AvaReviewAdded", col_start = 5, col_end = 7, text = "+4" },
    { group = "AvaReviewRemoved", col_start = 7, col_end = 9, text = "-1" },
    { group = "AvaReviewMuted", col_start = 9, col_end = 13, text = "dir/" },
}
local dark_adjusted = panel_cursor.adjust_fragment_foregrounds(dark_fragments, dark_palette, bright_background)
for _, fragment in ipairs(dark_adjusted) do
    local source_rgb = dark_palette[fragment.group]
    local baseline_foreground = contrast.increase_contrast(source_rgb, ten_percent_bright_background, 0.10)
    local baseline_ratio = contrast.contrast_ratio(baseline_foreground, ten_percent_bright_background)
    local boosted_ratio = contrast.contrast_ratio(fragment.fg, bright_background)
    assert(
        boosted_ratio >= 4.49,
        ("%s dark fragment must meet WCAG AA 4.5:1, got %.3f"):format(fragment.group, boosted_ratio)
    )
    assert(
        boosted_ratio > baseline_ratio,
        ("%s dark contrast must exceed a 10%% boost baseline (%.2f -> %.2f)"):format(
            fragment.group,
            baseline_ratio,
            boosted_ratio
        )
    )
    assert(
        fragment.fg == panel_cursor.boost_selection_foreground(source_rgb, bright_background),
        fragment.group .. " matches boost_selection_foreground"
    )
end
local dark_added_foreground = dark_adjusted[3].fg
assert(dark_added_foreground ~= 0xffffff, "pastel green AvaReviewAdded does not bleach to pure white")
assert(select(2, contrast.rgb_to_oklch(dark_added_foreground)) >= 0.06, "pastel green AvaReviewAdded retains green chroma")

-- Light-theme sidebar fragments darken cleanly to WCAG AA against the light selection background.
local light_selection_background = contrast.brighten_background(0xdce0e8, 0.05)
local light_palette = {
    Normal = 0x4c4f69,
    AvaReviewViewed = 0x40a02b,
    AvaReviewAdded = 0x116329,
    AvaReviewRemoved = 0xd20f39,
    AvaReviewMuted = 0x8c8fa1,
}
local light_adjusted = panel_cursor.adjust_fragment_foregrounds(dark_fragments, light_palette, light_selection_background)
for _, fragment in ipairs(light_adjusted) do
    local source_rgb = light_palette[fragment.group]
    local source_lightness = select(1, contrast.rgb_to_oklch(source_rgb))
    local adjusted_lightness = select(1, contrast.rgb_to_oklch(fragment.fg))
    local boosted_ratio = contrast.contrast_ratio(fragment.fg, light_selection_background)
    assert(adjusted_lightness < source_lightness, fragment.group .. " darkens on light selection background")
    assert(
        boosted_ratio >= 4.49,
        ("%s light fragment must meet WCAG AA 4.5:1, got %.3f"):format(fragment.group, boosted_ratio)
    )
end
assert(
    panel_cursor.boost_selection_foreground(nil, bright_background) == nil,
    "boost_selection_foreground returns nil for a non-numeric foreground"
)
assert(
    panel_cursor.boost_selection_foreground(0xabb2bf, nil) == nil,
    "boost_selection_foreground returns nil for a non-numeric background"
)

-- Long file and directory names spill past the sidebar; other rows never do.
assert(panel_cursor.plan_overflow({ kind = "file", path = "src/a.rs" }, 20, 40, 0, 120) == nil, "a fitting file stays inside the sidebar")
assert(panel_cursor.plan_overflow({ kind = "summary" }, 80, 40, 0, 120) == nil, "non file/dir rows do not overflow")
local extend = panel_cursor.plan_overflow({ kind = "file", path = "src/long.rs" }, 80, 40, 0, 120)
assert(extend and extend.kind == "extend" and extend.width == 80, "a line that fits on screen extends past the sidebar")
local directory_extend = panel_cursor.plan_overflow({ kind = "dir", path = "docs/guides" }, 70, 30, 10, 100)
assert(directory_extend and directory_extend.kind == "extend", "a long directory extends the same way")
local tooltip = panel_cursor.plan_overflow({ kind = "dir", path = "docs/very/long" }, 200, 40, 0, 100)
assert(tooltip and tooltip.kind == "tooltip" and tooltip.text == "docs/very/long", "a line wider than the screen becomes a path tooltip")

local tooltip_lines = panel_cursor.build_tooltip_lines("docs/very/long/path", 10)
assert(#tooltip_lines > 1, "a tooltip wraps the path inside its own width")
local rebuilt = {}
for _, tooltip_line in ipairs(tooltip_lines) do
    rebuilt[#rebuilt + 1] = tooltip_line:sub(2, -2)
end
assert(table.concat(rebuilt) == "docs/very/long/path", "tooltip wrapping keeps the full path")
assert(tooltip_lines[1]:sub(1, 1) == " " and tooltip_lines[1]:sub(-1) == " ", "tooltip lines keep a one-cell padding")

-- Focused panel: hidden cursor, brighter row, boosted fragments, overflow float.
vim.api.nvim_set_hl(0, "Normal", { fg = 0xabb2bf, bg = 0x282c34 })
vim.api.nvim_set_hl(0, "CursorLine", { bg = cursorline_background })
vim.api.nvim_set_hl(0, "AvaReviewAdded", { fg = 0x98c379 })
vim.api.nvim_set_hl(0, "AvaReviewRemoved", { fg = 0xe06c75 })

local extend_name = ("n"):rep(50)
local extend_line = "  " .. extend_name .. "  +4 -1"
local short_line = "  short.rs  +1 -0"
local tooltip_name = ("m"):rep(90)
local tooltip_line = "  " .. tooltip_name .. "  +2 -2"
local tooltip_path = "src/" .. tooltip_name .. ".rs"
local panel_buffer = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(panel_buffer, 0, -1, false, { extend_line, short_line, tooltip_line })
vim.cmd("topleft vsplit")
local panel_window = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_buf(panel_window, panel_buffer)
vim.api.nvim_win_set_width(panel_window, 24)
vim.api.nvim_set_option_value("wrap", false, { win = panel_window, scope = "local" })
vim.api.nvim_set_option_value("cursorline", true, { win = panel_window, scope = "local" })

local function spans_for(text, line_index)
    local plus_at = text:find("%+%d+", 1)
    local minus_at = text:find("%-%d+", 1)
    local plus_text = text:match("%+%d+")
    local minus_text = text:match("%-%d+")
    return {
        { line = line_index, col_start = plus_at - 1, col_end = plus_at - 1 + #plus_text, group = "AvaReviewAdded" },
        { line = line_index, col_start = minus_at - 1, col_end = minus_at - 1 + #minus_text, group = "AvaReviewRemoved" },
    }
end

local panel = {
    win = panel_window,
    buf = panel_buffer,
    rows = {
        [1] = { kind = "file", path = "src/" .. extend_name .. ".rs" },
        [2] = { kind = "file", path = "short.rs" },
        [3] = { kind = "file", path = tooltip_path },
    },
    highlights = {},
}
for _, span in ipairs(spans_for(extend_line, 0)) do
    panel.highlights[#panel.highlights + 1] = span
end
for _, span in ipairs(spans_for(short_line, 1)) do
    panel.highlights[#panel.highlights + 1] = span
end
for _, span in ipairs(spans_for(tooltip_line, 2)) do
    panel.highlights[#panel.highlights + 1] = span
end

local guicursor_before = vim.api.nvim_get_option_value("guicursor", {})
vim.api.nvim_win_set_cursor(panel_window, { 1, 0 })
panel_cursor.sync(panel)

local hidden_guicursor = vim.api.nvim_get_option_value("guicursor", {})
assert(hidden_guicursor:find("AvaReviewPanelHiddenCursor", 1, true), "focused panel hides the cursor block: " .. hidden_guicursor)
local winhighlight = vim.api.nvim_get_option_value("winhighlight", { win = panel_window, scope = "local" })
assert(winhighlight:find("CursorLine:AvaReviewPanelCursorLine", 1, true), "row uses the brightened cursorline: " .. winhighlight)
local cursorline_highlight = vim.api.nvim_get_hl(0, { name = "AvaReviewPanelCursorLine", link = false })
assert(cursorline_highlight.bg == bright_background, ("cursorline bg #%06x, expected #%06x"):format(cursorline_highlight.bg or 0, bright_background))

local selection_namespace = vim.api.nvim_create_namespace("ava-review-panel-selection")
local selection_marks = vim.api.nvim_buf_get_extmarks(panel_buffer, selection_namespace, 0, -1, { details = true })
local plus_column = extend_line:find("%+%d+", 1) - 1
local expected_normal_foreground = panel_cursor.boost_selection_foreground(0xabb2bf, bright_background)
local expected_added_foreground = panel_cursor.boost_selection_foreground(0x98c379, bright_background)
local has_boosted_added = false
local has_boosted_normal = false
for _, mark in ipairs(selection_marks) do
    local details = mark[4]
    local start_column = mark[3]
    if details and details.hl_group and start_column <= plus_column and (details.end_col or 0) > plus_column then
        local highlight = vim.api.nvim_get_hl(0, { name = details.hl_group, link = false })
        assert(type(highlight.fg) == "number", "added span has a numeric foreground")
        assert(highlight.fg == expected_added_foreground, "selected row added span matches boosted selection foreground")
        assert(
            contrast.contrast_ratio(highlight.fg, bright_background) >= 4.49,
            "the selected row boosts the added-count foreground above WCAG AA"
        )
        has_boosted_added = true
    elseif details and details.hl_group and start_column <= 2 and (details.end_col or 0) > 2 then
        local highlight = vim.api.nvim_get_hl(0, { name = details.hl_group, link = false })
        assert(highlight.fg == expected_normal_foreground, "selected row Normal span matches boosted selection foreground")
        has_boosted_normal = true
    end
end
assert(has_boosted_added, "the selected row covers the added count")
assert(has_boosted_normal, "the selected row boosts the default filename fragment")

local function overflow_windows()
    local found = {}
    for _, candidate in ipairs(vim.api.nvim_list_wins()) do
        local config = vim.api.nvim_win_get_config(candidate)
        if config.relative ~= "" and candidate ~= panel_window then
            found[#found + 1] = candidate
        end
    end
    return found
end

local extend_windows = overflow_windows()
assert(#extend_windows == 1, "one overflow window extends the long file row")
local extend_config = vim.api.nvim_win_get_config(extend_windows[1])
assert(extend_config.focusable == false, "the extension does not take focus")
assert(extend_config.width == vim.fn.strdisplaywidth(extend_line), "the extension is as wide as the full line")
assert(extend_config.border == "none" or extend_config.border == nil, "the extension has no block border")
local extension_buffer = vim.api.nvim_win_get_buf(extend_windows[1])
local extend_text = vim.api.nvim_buf_get_lines(extension_buffer, 0, -1, false)[1]
assert(extend_text == extend_line, "the extension shows the full line: " .. tostring(extend_text))
local extension_winhighlight = vim.api.nvim_get_option_value("winhighlight", { win = extend_windows[1], scope = "local" })
assert(
    extension_winhighlight:find("Normal:AvaReviewPanelCursorLine", 1, true),
    "extension float shares AvaReviewPanelCursorLine background"
)
local extension_marks = vim.api.nvim_buf_get_extmarks(extension_buffer, selection_namespace, 0, -1, { details = true })
local has_extension_boosted_added = false
for _, mark in ipairs(extension_marks) do
    local details = mark[4]
    if details and details.hl_group and mark[3] <= plus_column and (details.end_col or 0) > plus_column then
        local highlight = vim.api.nvim_get_hl(0, { name = details.hl_group, link = false })
        assert(highlight.fg == expected_added_foreground, "extension float added span matches sidebar boosted foreground")
        has_extension_boosted_added = true
    end
end
assert(has_extension_boosted_added, "extension float paints boosted fragment highlights")
assert(vim.api.nvim_get_current_win() == panel_window, "opening the extension leaves the sidebar focused")

vim.api.nvim_win_set_cursor(panel_window, { 2, 0 })
panel_cursor.sync(panel)
assert(#overflow_windows() == 0, "a short row closes the overflow window")
local short_marks = vim.api.nvim_buf_get_extmarks(panel_buffer, selection_namespace, { 0, 0 }, { 0, -1 }, { details = true })
assert(#short_marks == 0, "leaving the long row clears its contrast marks")

vim.api.nvim_win_set_cursor(panel_window, { 3, 0 })
panel_cursor.sync(panel)
local tooltip_windows = overflow_windows()
assert(#tooltip_windows == 1, "a line wider than the screen opens one tooltip")
local tooltip_config = vim.api.nvim_win_get_config(tooltip_windows[1])
assert(tooltip_config.border == "none" or tooltip_config.border == nil, "the tooltip has no type-hint border")
assert(tooltip_config.title == nil or tooltip_config.title == "", "the tooltip has no title")
assert(tooltip_config.width < vim.o.columns, "the tooltip stays narrower than the screen")
local tooltip_parts = {}
for _, tooltip_row in ipairs(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(tooltip_windows[1]), 0, -1, false)) do
    tooltip_parts[#tooltip_parts + 1] = tooltip_row:match("^%s*(.-)%s*$")
end
assert(table.concat(tooltip_parts) == tooltip_path, "the tooltip shows the full path")
local tooltip_highlight = vim.api.nvim_get_hl(0, { name = "AvaReviewPanelTooltip", link = false })
assert(tooltip_highlight.bg == bright_background, "tooltip shares the sidebar selection background")
assert(
    tooltip_highlight.fg == expected_normal_foreground,
    "tooltip foreground matches the boosted Normal foreground"
)

panel_cursor.clear(panel)
assert(#overflow_windows() == 0, "clearing the panel closes the tooltip")
assert(vim.api.nvim_get_option_value("guicursor", {}) == guicursor_before, "leaving the panel restores the cursor")
local cleared_highlight = vim.api.nvim_get_option_value("winhighlight", { win = panel_window, scope = "local" })
assert(not cleared_highlight:find("AvaReviewPanelCursorLine", 1, true), "leaving the panel restores the row background")
assert(#vim.api.nvim_buf_get_extmarks(panel_buffer, selection_namespace, 0, -1, {}) == 0, "leaving the panel restores fragment colors")

print("panel_cursor_spec: ok")
