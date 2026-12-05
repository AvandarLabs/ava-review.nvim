# JPR-9 Sidebar Row Highlight Brightness and Text Contrast Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reduce the left PR sidebar active-row highlight brightness by 5% (`0.10 -> 0.05`) and increase text contrast across all fragments, inline overflow extensions, and path tooltips with a WCAG AA floor (`4.5:1`) and hue/chroma preservation across dark and light colorschemes.

**Architecture:** Extend `lua/ava-review/highlights/contrast.lua`'s pure OKLCH `increase_contrast` function with optional `min_ratio` and `min_chroma_retention` options while preserving full 3-argument compatibility. Centralize sidebar selection brightness (`0.05`) and contrast boosting (`0.30` boost, `4.5` floor, `0.65` chroma retention) in `lua/ava-review/views/panel_cursor/fragments.lua` via `boost_selection_foreground`, reuse it in `overflow.lua` so row fragments, inline extensions, and tooltips stay visually consistent, and update Lua specs and active docs.

**Tech Stack:** Neovim Lua (`lua/ava-review/`), pure OKLCH / WCAG 2.1 color math, headless Neovim Lua spec suite (`./scripts/test-lua.sh`), `just check`.

---

## File Structure

- `lua/ava-review/highlights/contrast.lua`: Extend `increase_contrast(foreground_rgb, background_rgb, boost, opts)` with optional `min_ratio` and `min_chroma_retention` via monotonic OKLab lightness search helpers.
- `lua/ava-review/views/panel_cursor/fragments.lua`: Lower `BACKGROUND_BRIGHTEN` from `0.10` to `0.05`, raise contrast policy to `CONTRAST_BOOST = 0.30` with `MIN_CONTRAST_RATIO = 4.5` and `MIN_CHROMA_RETENTION = 0.65`, add `M.boost_selection_foreground`, and route `M.adjust_fragment_foregrounds` through it.
- `lua/ava-review/views/panel_cursor/overflow.lua`: Remove duplicated `CONTRAST_BOOST` constant and route `apply_tooltip_highlight` through `fragments_mod.boost_selection_foreground`.
- `lua/ava-review/views/panel_cursor/init.lua`: Re-export `M.boost_selection_foreground`.
- `tests/lua/highlights_contrast_spec.lua`: Add Red/Green TDD unit assertions covering `increase_contrast` backwards compatibility, `min_ratio` WCAG AA floor across dark/light/mid-tone backgrounds, `min_chroma_retention` preserving green hues without white bleaching, readability overriding chroma when below floor, and boundary inputs.
- `tests/lua/panel_cursor_spec.lua`: Update row-brightening expectations (`0.10 -> 0.05`), add dark and light colorscheme contrast assertions for `Normal`, `AvaReviewViewed`/`AvaReviewAdded`, `AvaReviewRemoved`, and `AvaReviewMuted`, and verify overflow extension marks and `AvaReviewPanelTooltip` highlight consistency in headless Neovim.
- `README.md`, `docs/architecture.md`, `docs/decisions.md`: Update active docs to describe the 5% OKLab row brightening and WCAG-AA-floored, chroma-preserving contrast adjustment.

---

### Task 1: Add WCAG floor and chroma-retention options to `contrast.increase_contrast`

**Files:**
- Modify: `lua/ava-review/highlights/contrast.lua:182-241`
- Test: `tests/lua/highlights_contrast_spec.lua`

- [ ] **Step 1: Write failing tests in `tests/lua/highlights_contrast_spec.lua`**

Append the following `increase_contrast` option tests right before `print("highlights_contrast_spec: ok")` in `tests/lua/highlights_contrast_spec.lua`:

```lua
-- increase_contrast backwards compatibility, WCAG floor (min_ratio), and chroma retention.
local dark_sel_bg = contrast.brighten_background(0x2c323c, 0.05)
assert(contrast.increase_contrast(0x98c379, dark_sel_bg, 0) == 0x98c379, "zero boost without floor returns original")
assert(contrast.increase_contrast(nil, dark_sel_bg, 0.30) == nil, "non-numeric fg returns unchanged")
assert(contrast.increase_contrast(0x98c379, nil, 0.30) == 0x98c379, "non-numeric bg returns unchanged")

local selection_opts = { min_ratio = 4.5, min_chroma_retention = 0.65 }

-- Low-contrast dark, light, and mid-tone colors all reach the WCAG AA 4.5:1 floor.
local floor_cases = {
    { name = "onedark muted", fg = 0x5c6370, bg = dark_sel_bg },
    { name = "kanagawa red", fg = 0xc34043, bg = contrast.brighten_background(0x363646, 0.05) },
    { name = "pure blue on dark", fg = 0x0000ff, bg = dark_sel_bg },
    { name = "same as dark bg", fg = dark_sel_bg, bg = dark_sel_bg },
    { name = "mid grey same as bg", fg = 0x808080, bg = 0x808080 },
    { name = "catppuccin latte green", fg = 0x40a02b, bg = contrast.brighten_background(0xdce0e8, 0.05) },
    { name = "solarized light green", fg = 0x859900, bg = contrast.brighten_background(0xeee8d5, 0.05) },
    { name = "catppuccin latte muted", fg = 0x8c8fa1, bg = contrast.brighten_background(0xdce0e8, 0.05) },
}
for _, case in ipairs(floor_cases) do
    local boosted = contrast.increase_contrast(case.fg, case.bg, 0.30, selection_opts)
    local ratio = contrast.contrast_ratio(boosted, case.bg)
    assert(ratio >= 4.49, ("%s must reach WCAG AA 4.5:1, got %.3f (#%06x)"):format(case.name, ratio, boosted))
end

-- Zero boost with an explicit min_ratio floor still lifts colors below the floor.
local floor_only = contrast.increase_contrast(0x5c6370, dark_sel_bg, 0, { min_ratio = 4.5 })
assert(contrast.contrast_ratio(floor_only, dark_sel_bg) >= 4.49, "min_ratio lifts even when boost is zero")

-- High-lightness greens gain contrast without bleaching to pure white when min_chroma_retention is set.
local chroma_cases = {
    { name = "nvim default green", fg = 0xb3f6c0, bg = contrast.brighten_background(0x2c2e33, 0.05) },
    { name = "dracula vivid green", fg = 0x50fa7b, bg = contrast.brighten_background(0x44475a, 0.05) },
    { name = "onedark green", fg = 0x98c379, bg = dark_sel_bg },
}
for _, case in ipairs(chroma_cases) do
    local _, orig_chroma, orig_hue = contrast.rgb_to_oklch(case.fg)
    local boosted = contrast.increase_contrast(case.fg, case.bg, 0.30, selection_opts)
    local _, new_chroma, new_hue = contrast.rgb_to_oklch(boosted)
    assert(boosted ~= 0xffffff, case.name .. " must not bleach into pure white")
    assert(
        contrast.contrast_ratio(boosted, case.bg) > contrast.contrast_ratio(case.fg, case.bg),
        case.name .. " contrast increases against selection background"
    )
    assert(
        new_chroma >= orig_chroma * 0.60,
        ("%s retains chromaticity (%.3f -> %.3f)"):format(case.name, orig_chroma, new_chroma)
    )
    assert(angular_diff_deg(orig_hue, new_hue) < 3.0, case.name .. " keeps OKLCH hue locked")
end

-- Achromatic/near-neutral foregrounds are unrestricted by chroma retention and reach crisp white/black.
local nvim_default_normal = contrast.increase_contrast(0xe0e2ea, contrast.brighten_background(0x2c2e33, 0.05), 0.30, selection_opts)
assert(nvim_default_normal == 0xffffff, "achromatic near-white Normal reaches pure white on dark selection bg")
local light_default_normal = contrast.increase_contrast(0x14161b, contrast.brighten_background(0xc4c6cd, 0.05), 0.30, selection_opts)
assert(light_default_normal == 0x000000, "achromatic near-black Normal reaches pure black on light selection bg")
assert(contrast.increase_contrast(0xffffff, dark_sel_bg, 0.30, selection_opts) == 0xffffff, "pure white stays white")
assert(
    contrast.increase_contrast(0x000000, contrast.brighten_background(0xeaeef2, 0.05), 0.30, selection_opts) == 0x000000,
    "pure black stays black"
)
```

- [ ] **Step 2: Run `highlights_contrast_spec.lua` to verify it fails**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/highlights_contrast_spec.lua`
Expected: FAIL on `onedark muted must reach WCAG AA 4.5:1` because `increase_contrast` ignores `opts`.

- [ ] **Step 3: Implement `opts` (`min_ratio` and `min_chroma_retention`) in `lua/ava-review/highlights/contrast.lua`**

Replace `contrast_along_lightness` and `M.increase_contrast` in `lua/ava-review/highlights/contrast.lua` with:

```lua
--- Searches OKLab lightness from `lightness` toward white or black until the
--- contrast against `background_rgb` reaches `target_ratio`. When `min_chroma`
--- is set, restricts the search to lightness values that keep at least
--- `min_chroma` in sRGB gamut.
local function search_contrast_along_lightness(
    lightness,
    chroma,
    hue,
    background_rgb,
    bg_lightness,
    target_ratio,
    move_lighter,
    min_chroma
)
    local near = move_lighter and math.max(lightness, bg_lightness) or math.min(lightness, bg_lightness)
    local extreme_lightness = move_lighter and 1 or 0
    local far = extreme_lightness
    local best_rgb = select(1, M.oklch_to_rgb_clamped(lightness, chroma, hue))
    local best_ratio = M.contrast_ratio(best_rgb, background_rgb)
    for _ = 1, 18 do
        local mid = (near + far) * 0.5
        local candidate, clamped_chroma = M.oklch_to_rgb_clamped(mid, chroma, hue)
        local ratio = M.contrast_ratio(candidate, background_rgb)
        local keeps_chroma = min_chroma == nil or clamped_chroma >= min_chroma
        if keeps_chroma and ratio >= target_ratio - 1e-4 then
            best_rgb, best_ratio, far = candidate, ratio, mid
        elseif not keeps_chroma then
            far = mid
        else
            if ratio > best_ratio then
                best_rgb, best_ratio = candidate, ratio
            end
            near = mid
        end
    end
    if min_chroma == nil then
        local extreme = select(1, M.oklch_to_rgb_clamped(extreme_lightness, chroma, hue))
        local extreme_ratio = M.contrast_ratio(extreme, background_rgb)
        if extreme_ratio > best_ratio and best_ratio < target_ratio - 1e-3 then
            return extreme, extreme_ratio
        end
    end
    return best_rgb, best_ratio
end

local function search_unconstrained_contrast(
    lightness,
    chroma,
    hue,
    background_rgb,
    bg_lightness,
    target_ratio,
    prefer_lighter
)
    local primary_rgb, primary_ratio = search_contrast_along_lightness(
        lightness, chroma, hue, background_rgb, bg_lightness, target_ratio, prefer_lighter, nil
    )
    if primary_ratio >= target_ratio - 1e-3 then
        return primary_rgb
    end
    local other_rgb, other_ratio = search_contrast_along_lightness(
        lightness, chroma, hue, background_rgb, bg_lightness, target_ratio, not prefer_lighter, nil
    )
    return other_ratio > primary_ratio and other_rgb or primary_rgb
end

local function resolve_contrast_options(opts)
    if type(opts) ~= "table" then
        return 0, nil
    end
    local raw_floor = tonumber(opts.min_ratio) or 0
    local floor_ratio = raw_floor > 0 and math.min(21, raw_floor) or 0
    local raw_retention = tonumber(opts.min_chroma_retention) or 0
    local chroma_retention = raw_retention > 0 and math.min(1, raw_retention) or nil
    return floor_ratio, chroma_retention
end

--- Raises the WCAG contrast of `foreground_rgb` against `background_rgb` by
--- `boost` (0.10 means 10%) by moving OKLab lightness away from the background
--- and locking hue. Optional `opts` accepts `min_ratio` (a WCAG contrast floor
--- in `(0, 21]`) and `min_chroma_retention` (fraction of OKLCH chroma kept for
--- chromatic colors once `min_ratio` is met). A color that cannot gain that
--- much contrast moves as far as the gamut allows. Zero boost without a
--- `min_ratio` floor, or non-numeric inputs, returns `foreground_rgb`.
function M.increase_contrast(foreground_rgb, background_rgb, boost, opts)
    if type(foreground_rgb) ~= "number" or type(background_rgb) ~= "number" then
        return foreground_rgb
    end
    local fraction = math.max(0, tonumber(boost) or 0)
    local floor_ratio, chroma_retention = resolve_contrast_options(opts)
    if fraction <= 0 and floor_ratio <= 0 then
        return foreground_rgb
    end
    local original_ratio = M.contrast_ratio(foreground_rgb, background_rgb)
    local target_ratio = math.min(21, math.max(original_ratio * (1 + fraction), floor_ratio))
    if target_ratio <= original_ratio + 1e-4 then
        return foreground_rgb
    end
    local lightness, chroma, hue = M.rgb_to_oklch(foreground_rgb)
    local background_lightness = select(1, M.rgb_to_oklch(background_rgb))
    local prefer_lighter = lightness >= background_lightness
    if chroma_retention and chroma > CHROMATIC_CHROMA_FLOOR then
        local preserved_rgb, preserved_ratio = search_contrast_along_lightness(
            lightness,
            chroma,
            hue,
            background_rgb,
            background_lightness,
            target_ratio,
            prefer_lighter,
            chroma * chroma_retention
        )
        if preserved_ratio >= target_ratio - 1e-3 or floor_ratio <= 0 or preserved_ratio >= floor_ratio - 1e-3 then
            return preserved_rgb
        end
        return search_unconstrained_contrast(
            lightness, chroma, hue, background_rgb, background_lightness, floor_ratio, prefer_lighter
        )
    end
    return search_unconstrained_contrast(
        lightness, chroma, hue, background_rgb, background_lightness, target_ratio, prefer_lighter
    )
end
```

- [ ] **Step 4: Run `highlights_contrast_spec.lua` and `panel_cursor_spec.lua` to verify pass**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/highlights_contrast_spec.lua && nvim --headless -u NONE -i NONE -l tests/lua/panel_cursor_spec.lua`
Expected: `highlights_contrast_spec: ok` and exit code `0`.

- [ ] **Step 5: Commit Task 1**

```bash
git add lua/ava-review/highlights/contrast.lua tests/lua/highlights_contrast_spec.lua
git commit -m "feat(highlights): add min_ratio floor and chroma retention to increase_contrast"
```

---

### Task 2: Tone down sidebar row highlight by 5% and apply unified contrast boost across row, extension, and tooltip

**Files:**
- Modify: `lua/ava-review/views/panel_cursor/fragments.lua:1-68,215-223`
- Modify: `lua/ava-review/views/panel_cursor/overflow.lua:1-10,129-138`
- Modify: `lua/ava-review/views/panel_cursor/init.lua:14-18`
- Test: `tests/lua/panel_cursor_spec.lua`

- [ ] **Step 1: Update and expand `tests/lua/panel_cursor_spec.lua` first (Red)**

Update `tests/lua/panel_cursor_spec.lua` so it asserts:
1. `bright_bg = contrast.brighten_background(cursorline_bg, 0.05)` (5% reduction from old `0.10`, strictly dimmer than `contrast.brighten_background(cursorline_bg, 0.10)`).
2. `adjust_fragment_foregrounds` boosts dark-theme `Normal`, `AvaReviewViewed`/`AvaReviewAdded` (green), `AvaReviewRemoved` (red), and `AvaReviewMuted` (muted grey) to `>= 4.5:1` and strictly stronger than the old 10% boost, while keeping bright/pastel greens chromatic (not `#ffffff`).
3. `adjust_fragment_foregrounds` darkens light-theme `Normal`, `AvaReviewViewed`/`AvaReviewAdded`, `AvaReviewRemoved`, and `AvaReviewMuted` to `>= 4.5:1` against a light selection background (`GitHub Light` and `Catppuccin Latte`).
4. `panel_cursor.sync(panel)` sets `AvaReviewPanelCursorLine.bg == bright_bg` (the 5% brightened background), paints matching boosted fragment marks onto both the sidebar buffer and the inline overflow extension float buffer, and defines `AvaReviewPanelTooltip` with `bg == bright_bg` and `fg == panel_cursor.boost_selection_foreground(0xabb2bf, bright_bg)`.
5. Print `"panel_cursor_spec: ok"` at the end so test output is explicit.

Exact changes in `tests/lua/panel_cursor_spec.lua`:
- Update lines 17-27 to verify `0.05` brightening and that `after_l < select(1, contrast.rgb_to_oklch(contrast.brighten_background(cursorline_bg, 0.10)))`.
- Keep the 3-arg `contrast.increase_contrast(..., 0.10)` regression test block (still testing `contrast.increase_contrast` against `bright_bg`), and expand lines 85-101 to test `panel_cursor.adjust_fragment_foregrounds` on:
  - Dark theme (`Normal = 0xabb2bf`, `AvaReviewViewed = 0x98c379`, `AvaReviewAdded = 0xb3f6c0`, `AvaReviewRemoved = 0xe06c75`, `AvaReviewMuted = 0x5c6370`) over `bright_bg`: every group reaches `>= 4.49` contrast ratio, exceeds the old 10% boost against `old_bright_bg`, and `AvaReviewAdded` (`#b3f6c0`) stays chromatic (`~= 0xffffff`, chroma `>= 0.06`).
  - Light theme (`Normal = 0x4c4f69`, `AvaReviewViewed = 0x40a02b`, `AvaReviewRemoved = 0xd20f39`, `AvaReviewMuted = 0x8c8fa1`) over `light_sel_bg = contrast.brighten_background(0xdce0e8, 0.05)`: every group darkens relative to source lightness and reaches `>= 4.49` contrast ratio.
- In the focused headless Neovim test block (lines 180-249):
  - Assert `cursorline_hl.bg == bright_bg`.
  - Assert both `Normal` and `AvaReviewAdded` fragments on the selected row reach `>= 4.49` and match `panel_cursor.boost_selection_foreground`.
  - Assert the inline overflow extension float uses `AvaReviewPanelCursorLine` in `winhighlight` and has boosted extmarks in `selection_namespace` matching the sidebar row's boosted `AvaReviewAdded` foreground.
  - Assert the tooltip float uses `AvaReviewPanelTooltip` with `bg == bright_bg` and `fg == panel_cursor.boost_selection_foreground(0xabb2bf, bright_bg)`.
  - Print `"panel_cursor_spec: ok"` on the final line.

- [ ] **Step 2: Run `panel_cursor_spec.lua` to verify it fails**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/panel_cursor_spec.lua`
Expected: FAIL because `BACKGROUND_BRIGHTEN` is still `0.10`, `CONTRAST_BOOST` is still `0.10`, and `panel_cursor.boost_selection_foreground` is nil.

- [ ] **Step 3: Implement changes in `fragments.lua`, `overflow.lua`, and `init.lua`**

In `lua/ava-review/views/panel_cursor/fragments.lua`:
- Set:
```lua
local BACKGROUND_BRIGHTEN = 0.05
local CONTRAST_BOOST = 0.30
local MIN_CONTRAST_RATIO = 4.5
local MIN_CHROMA_RETENTION = 0.65
local SELECTION_CONTRAST_OPTS = {
    min_ratio = MIN_CONTRAST_RATIO,
    min_chroma_retention = MIN_CHROMA_RETENTION,
}
local SELECTION_PRIORITY = 5000
```
- Add `M.boost_selection_foreground`:
```lua
--- Raises `foreground_rgb`'s contrast against `background_rgb` using the
--- sidebar selection contrast boost, WCAG AA floor, and chroma retention.
--- Returns nil when either input is non-numeric.
function M.boost_selection_foreground(foreground_rgb, background_rgb)
    if type(foreground_rgb) ~= "number" or type(background_rgb) ~= "number" then
        return nil
    end
    return contrast.increase_contrast(foreground_rgb, background_rgb, CONTRAST_BOOST, SELECTION_CONTRAST_OPTS)
end
```
- Update `M.adjust_fragment_foregrounds` docstring and body to use `M.boost_selection_foreground(foreground, background_rgb)`.

In `lua/ava-review/views/panel_cursor/overflow.lua`:
- Remove `local contrast = require("ava-review.highlights.contrast")` and `local CONTRAST_BOOST = 0.10`.
- Update `apply_tooltip_highlight`:
```lua
local function apply_tooltip_highlight(background)
    local normal_fg = fragments_mod.get_highlight_foreground("Normal")
    local foreground = fragments_mod.boost_selection_foreground(normal_fg, background)
    local spec = { bg = background, ctermbg = fragments_mod.cterm_color(background) }
    if type(foreground) == "number" then
        spec.fg = foreground
        spec.ctermfg = fragments_mod.cterm_color(foreground)
    end
    vim.api.nvim_set_hl(0, "AvaReviewPanelTooltip", spec)
end
```

In `lua/ava-review/views/panel_cursor/init.lua`:
- Re-export `M.boost_selection_foreground = fragments_mod.boost_selection_foreground`.

- [ ] **Step 4: Run `panel_cursor_spec.lua` and full Lua spec suite to verify pass**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/panel_cursor_spec.lua && ./scripts/test-lua.sh`
Expected: `panel_cursor_spec: ok` and all Lua specs pass with exit code `0`.

- [ ] **Step 5: Commit Task 2**

```bash
git add lua/ava-review/views/panel_cursor/fragments.lua lua/ava-review/views/panel_cursor/overflow.lua lua/ava-review/views/panel_cursor/init.lua tests/lua/panel_cursor_spec.lua
git commit -m "fix(panel): tone down sidebar row highlight brightness and raise fragment contrast"
```

---

### Task 3: Update active documentation (`README.md`, `docs/architecture.md`, `docs/decisions.md`)

**Files:**
- Modify: `README.md:126-131`
- Modify: `docs/architecture.md:330,356-357`
- Modify: `docs/decisions.md` (append sidebar selection contrast decision entry)

- [ ] **Step 1: Update `README.md`**

Update lines 126-131 of `README.md` to state that the focused sidebar row background is 5% brighter in OKLab, and each text fragment (as well as overflow extensions and tooltips) boosts contrast by 30% with a WCAG AA 4.5:1 floor while preserving hue and chroma across dark and light colorschemes.

- [ ] **Step 2: Update `docs/architecture.md`**

Update:
- The `ava-review.highlights` table row (line 330) to document `increase_contrast`'s optional `min_ratio` WCAG contrast floor and `min_chroma_retention` chromatic color preservation.
- The `ava-review.views.panel` and `ava-review.views.panel_cursor` table rows (lines 356-357) to document the 5% OKLab row brightening (`BACKGROUND_BRIGHTEN = 0.05`) and shared `boost_selection_foreground` helper (30% boost, 4.5:1 floor, 65% chroma retention) used across the sidebar row, inline overflow extensions, and `AvaReviewPanelTooltip`.

- [ ] **Step 3: Append a concise decision entry in `docs/decisions.md`**

Document the decision, rationale (5% brightening prevents washing out pure white text and harsh dark-theme highlight bands; 30% boost + 4.5:1 floor + 65% chroma retention keeps default/white, green `AvaReviewViewed`/`AvaReviewAdded`, red, and muted text crisp without bleaching bright greens to white across dark and light colorschemes), and consequences.

- [ ] **Step 4: Run `just check` and verify zero em dashes in modified files**

Run: `just check`
Expected: formatting, clippy, Rust tests, and all Lua specs pass with exit code `0`.

- [ ] **Step 5: Commit Task 3**

```bash
git add README.md docs/architecture.md docs/decisions.md
git commit -m "docs: document JPR-9 sidebar highlight brightness and contrast adjustments"
```

---

### Task 4: Post-implementation code review, full diff-review, and walkthrough archive

- [ ] **Step 1: Run `/avandar-code-review` across the branch**
  - Inspect all changes on `jpsyx/feat/jpr-9-sidebar-highlight-contrast` against `main` following the `avandar-code-review` skill instructions.
  - Fix every violation surfaced, run `just check`, and commit review fixes if any changes were made.
- [ ] **Step 2: Run full `/diff-review` (Initial mode, never walkthrough-only)**
  - Follow the `diff-review` skill to produce `.difit/` review comments/guides and `.difit/<stem>-walkthrough.md`.
- [ ] **Step 3: Archive and commit the walkthrough**
  - Copy `.difit/<stem>-walkthrough.md` to `docs/code-walkthroughs/2026-12-03_jpr-9-sidebar-highlight-contrast.md`, ensure no untracked temporary `.difit/` files pollute git status (or keep `.difit/` ignored if gitignored), run final `just check`, and commit the walkthrough file.
