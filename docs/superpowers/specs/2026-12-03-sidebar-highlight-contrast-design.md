# Tone Down Sidebar Row Highlight Brightness and Increase Text Contrast (`JPR-9`) Design

## Intent and Why

The left PR sidebar panel hides the block cursor while focused and highlights the active row by brightening `CursorLine.bg` in OKLab (`BACKGROUND_BRIGHTEN = 0.10`) and raising each text fragment's WCAG contrast against that background (`CONTRAST_BOOST = 0.10`). In practice, this combination produces two legibility problems:

1. **Overly bright selection band:** Brightening `CursorLine.bg` by 10% of the remaining OKLab lightness toward white produces a harsh grey highlight band on dark colorschemes (for example OneDark `#2c323c -> #3d444e`, Dracula `#44475a -> #54576b`, Neovim default dark `#2c2e33 -> #3e4045`), which immediately cuts foreground contrast by 25-50% relative to `Normal.bg` and leaves pure white text (`#ffffff`, already at `L = 1.0`) unable to compensate.
2. **Washed-out text fragments (especially green and default/white text):** A flat 10% multiplicative contrast boost does not recover the contrast lost on the brighter row background. Mid-tone greens (`AvaReviewViewed`, `AvaReviewAdded`), default filenames (`Normal`), reds (`AvaReviewRemoved`), and muted directory labels (`AvaReviewMuted`) stay dimmer than on unselected rows or fall well below WCAG AA (`4.5:1`) on both dark and light colorschemes. Conversely, naively raising a multiplicative contrast boost without chroma awareness pushes already-high-lightness chromatic greens (such as Neovim default `#b3f6c0`, Catppuccin Mocha `#a6e3a1`, or Dracula `#50fa7b`) into the sRGB lightness ceiling near `L = 1.0`, clamping their chroma to near zero and bleaching green checkmarks and `+N` counts into pure white.

`JPR-9` tones down the sidebar selection background brightness by 5% (`0.10 -> 0.05`) and upgrades foreground contrast adjustment so every semantic text fragment on the highlighted row, its inline overflow extension, and its path tooltip stays crisp, readable, and true to its hue across both dark and light colorschemes.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Reduce the left sidebar selection row background brightness by 5% (`BACKGROUND_BRIGHTEN`: `0.10 -> 0.05`) in `lua/ava-review/views/panel_cursor/fragments.lua`.
  - Extend `contrast.increase_contrast(foreground_rgb, background_rgb, boost, opts)` in `lua/ava-review/highlights/contrast.lua` with optional `min_ratio` (WCAG readability floor) and `min_chroma_retention` (chromatic color preservation above the readability floor), while keeping 3-argument callers 100% backwards-compatible.
  - Raise sidebar selection contrast via a single shared helper in `lua/ava-review/views/panel_cursor/fragments.lua` using `CONTRAST_BOOST = 0.30`, `MIN_CONTRAST_RATIO = 4.5` (WCAG AA normal text), and `MIN_CHROMA_RETENTION = 0.65`.
  - Keep inline overflow extensions and path tooltips (`AvaReviewPanelTooltip`) visually consistent with the highlighted sidebar row by sharing the same background and foreground-contrast helper across `fragments.lua` and `overflow.lua` (removing the duplicated `CONTRAST_BOOST` constant in `overflow.lua`).
  - Verify behavior on both dark and light colorschemes (including white/neutral filenames, green `AvaReviewViewed`/`AvaReviewAdded`, red `AvaReviewRemoved`, muted `AvaReviewMuted`, and high-lightness pastel/vivid greens) with unit and headless Neovim specs in `tests/lua/highlights_contrast_spec.lua` and `tests/lua/panel_cursor_spec.lua`.
  - Update active documentation (`README.md`, `docs/architecture.md`, `docs/decisions.md`) and pass `just check`.
- **Non-Goals:**
  - Changing diff line background tints (`AvaReviewDiffAdd`, `AvaReviewDiffDelete`) or diff foreground lifting (`contrast.adjust_fg_for_diff_bg`).
  - Adding new `:AvaReview` commands, CLI flags, keybindings, or user configuration options in `setup()`.
  - Changing non-highlighted sidebar row rendering or highlight group links (`AvaReviewViewed`, `AvaReviewAdded`, `AvaReviewRemoved`, `AvaReviewMuted`, etc.).
  - Modifying any Rust crates (`crates/`), JSON-RPC protocol, or historical specs/plans/walkthroughs.
- **Anti-Goals:**
  - Hardcoding theme-specific RGB lookup tables for sidebar selection colors.
  - Bleaching vivid or pastel green semantic highlights (`AvaReviewViewed`, `AvaReviewAdded`) into pure white `#ffffff` in pursuit of excess contrast above WCAG AA.
  - Leaving `overflow.lua` with a separate contrast boost constant that drifts from `fragments.lua`.

## Approaches Considered

1. **Toned-down 5% OKLab row brightening + contrast-boosted, WCAG-AA-floored, chroma-preserving `increase_contrast` shared by row, extension, and tooltip (Chosen):**
   - Lowers `BACKGROUND_BRIGHTEN` from `0.10` to `0.05` so the selection row stays clearly visible without washing out dark themes or clipping pure white text's contrast.
   - Adds optional `opts = { min_ratio, min_chroma_retention }` to `contrast.increase_contrast`. Because `max(contrast(white, bg), contrast(black, bg)) >= sqrt(21) ~ 4.583 > 4.5` for every 24-bit sRGB background, `min_ratio = 4.5` is mathematically achievable on every dark, light, or mid-tone colorscheme.
   - Preserves at least 65% of original OKLCH chroma for chromatic colors (`chroma > 0.025`) once contrast meets `min_ratio`, keeping green checkmarks and `+N` badges unmistakably green while still lifting them crisply. Achromatic/near-neutral text (`Normal` white/grey filenames, neutral `AvaReviewMuted`) boosts freely all the way to crisp white or black.
   - Centralizes `boost_selection_foreground` in `fragments.lua` so the sidebar row, inline overflow extension, and `AvaReviewPanelTooltip` float always match.
2. **Constant-only bump (`BACKGROUND_BRIGHTEN = 0.05`, `CONTRAST_BOOST = 0.30` without a floor or chroma guard) (Rejected):**
   - Low-contrast colors on darker or mid-tone cursorlines (such as `AvaReviewMuted` at `1.2-2.2:1`, Catppuccin Latte green `#40a02b` at `2.57:1`, Solarized Light green `#859900` at `2.64:1`, or Kanagawa green `#76946a` at `3.05:1`) remain below WCAG AA.
   - High-lightness greens (`#b3f6c0` in Neovim default dark, `#50fa7b` in Dracula, `#a6e3a1` in Catppuccin Mocha) hit the sRGB upper gamut boundary and bleach into `#ffffff` or nearly colorless off-white.
3. **Reuse `contrast.adjust_fg_for_diff_bg` for sidebar selection (Rejected):**
   - `adjust_fg_for_diff_bg` is designed around green/red diff background tints with a same-hue guard and fixed `0.95/0.96` lightness caps; it does not enforce a WCAG contrast ratio floor against neutral `CursorLine` backgrounds and prevents achromatic filenames from reaching pure white `#ffffff` or pure black `#000000`.

## Component Design

### 1. Contrast Math (`lua/ava-review/highlights/contrast.lua`)

Keep `M.brighten_background(rgb, amount)` unchanged in signature and behavior (moving `rgb` toward white by `amount` of remaining OKLab lightness).

Extend `M.increase_contrast(foreground_rgb, background_rgb, boost, opts)`:

- **Inputs & backwards compatibility:**
  - Validate numeric `foreground_rgb` and `background_rgb`; return `foreground_rgb` unchanged otherwise.
  - `fraction = math.max(0, tonumber(boost) or 0)`.
  - Parse optional `opts` table:
    - `min_ratio`: positive number, clamped to `[0, 21]` (`floor_ratio`).
    - `min_chroma_retention`: positive number in `(0, 1]` (`chroma_retention`).
  - When `fraction <= 0` and `floor_ratio <= 0`, return `foreground_rgb` unchanged (preserves existing zero-boost behavior).
  - Compute `original_ratio = M.contrast_ratio(foreground_rgb, background_rgb)` and `target_ratio = math.min(21, math.max(original_ratio * (1 + fraction), floor_ratio))`. If `target_ratio <= original_ratio + 1e-4`, return `foreground_rgb`.
- **Monotonic lightness search helper (`search_contrast_along_lightness`):**
  - Accepts `(lightness, chroma, hue, background_rgb, bg_lightness, target_ratio, move_lighter, min_chroma)`.
  - Starts the search bracket at `near = move_lighter and math.max(lightness, bg_lightness) or math.min(lightness, bg_lightness)` when flipping across `bg_lightness` (keeping `near = lightness` in the primary direction where `lightness` is already on that side of `bg_lightness`), and `far = move_lighter and 1 or 0`. This guarantees monotonic contrast along `[near, far]`.
  - Runs 18 binary-search iterations using `M.oklch_to_rgb_clamped(mid, chroma, hue)`:
    - If `min_chroma` is set and `clamped_chroma < min_chroma`, pull `far = mid` (inside the chroma-preserving region).
    - Else if `ratio >= target_ratio - 1e-4`, record best and pull `far = mid` (minimum lightness shift reaching target).
    - Else track best improving ratio and advance `near = mid`.
  - When `min_chroma == nil`, also check the `extreme_lightness` endpoint (`1` or `0`) so pure white/black is reachable when needed.
- **Chroma-preserving vs readability-floor resolution (`resolve_chromatic_contrast`):**
  - When `chroma_retention` is set and `chroma > CHROMATIC_CHROMA_FLOOR` (`0.025`):
    - First run `search_contrast_along_lightness` in `prefer_lighter` with `min_chroma = chroma * chroma_retention` toward `target_ratio`.
    - If `preserved_ratio >= target_ratio - 1e-3`, return `preserved_rgb`.
    - If `floor_ratio <= 0` or `preserved_ratio >= floor_ratio - 1e-3`, return `preserved_rgb` (readability is satisfied without bleaching the hue).
    - Otherwise (readability floor not yet met), run unconstrained search toward `floor_ratio` in `prefer_lighter`, falling back to `not prefer_lighter` if needed, so readability always wins while preserving as much chroma as possible.
  - Otherwise (achromatic foreground or no `min_chroma_retention`), run unconstrained search toward `target_ratio` in `prefer_lighter`, falling back to `not prefer_lighter` if needed.

All helper functions stay well under 45 lines.

### 2. Sidebar Row Selection Styling (`lua/ava-review/views/panel_cursor/fragments.lua`)

- Update module constants:
  - `BACKGROUND_BRIGHTEN = 0.05` (down 5% from `0.10`)
  - `CONTRAST_BOOST = 0.30` (up from `0.10`)
  - `MIN_CONTRAST_RATIO = 4.5`
  - `MIN_CHROMA_RETENTION = 0.65`
  - `SELECTION_CONTRAST_OPTS = { min_ratio = MIN_CONTRAST_RATIO, min_chroma_retention = MIN_CHROMA_RETENTION }`
- Add exported pure helper `M.boost_selection_foreground(foreground_rgb, background_rgb)`:
  - Returns `nil` when either argument is not a number; otherwise returns `contrast.increase_contrast(foreground_rgb, background_rgb, CONTRAST_BOOST, SELECTION_CONTRAST_OPTS)`.
- Update `M.adjust_fragment_foregrounds(fragments, fg_by_group, background_rgb)` to call `M.boost_selection_foreground(foreground, background_rgb)` so every fragment on the selected row (including `Normal`, `AvaReviewViewed`, `AvaReviewAdded`, `AvaReviewRemoved`, `AvaReviewMuted`, `AvaReviewDismissed`, `AvaReviewTitle`, etc.) uses the unified contrast rule.
- `M.apply_selection_background(win)` continues calling `contrast.brighten_background(M.get_cursorline_bg(), BACKGROUND_BRIGHTEN)` with the new `0.05` constant.

### 3. Overflow Extensions and Tooltips (`lua/ava-review/views/panel_cursor/overflow.lua` and `init.lua`)

- Remove the duplicated `local CONTRAST_BOOST = 0.10` constant and direct `contrast` require from `lua/ava-review/views/panel_cursor/overflow.lua`.
- Update `apply_tooltip_highlight(background)` in `overflow.lua` to compute `foreground = fragments_mod.boost_selection_foreground(normal_fg, background)`, ensuring `AvaReviewPanelTooltip` uses the exact same toned-down `background` and boosted `Normal` foreground as the sidebar row.
- Inline overflow extensions (`show_extension`) already use `AvaReviewPanelCursorLine` for their window highlight and paint the same contrast-adjusted `fragments` via `fragments_mod.paint_fragments`, staying automatically in sync.
- Re-export `M.boost_selection_foreground = fragments_mod.boost_selection_foreground` on `lua/ava-review/views/panel_cursor/init.lua` alongside `adjust_fragment_foregrounds` for direct unit testability.

### 4. Test Coverage

- **`tests/lua/highlights_contrast_spec.lua`:**
  - Verify 3-argument `increase_contrast` backwards compatibility (zero boost returns original color; positive boost raises contrast while keeping hue).
  - Verify `opts.min_ratio = 4.5` enforces WCAG AA across low-contrast dark-theme colors (muted grey `#5c6370`, dark red `#c34043`, pure blue `#0000ff`, same-as-background `#353b45`), mid-grey same-as-background (`#808080`, flipping direction to black), and light-theme low-contrast colors (Catppuccin Latte green `#40a02b`, Solarized Light green `#859900`, muted `#8c8fa1`).
  - Verify `opts.min_chroma_retention = 0.65` prevents high-lightness chromatic greens (Neovim default dark `#b3f6c0`, Dracula `#50fa7b`) from bleaching to white while still increasing their contrast and locking OKLCH hue, and verify achromatic foregrounds (`#e0e2ea`, `#abb2bf`) are unrestricted and reach crisp near-white/white.
  - Verify `opts.min_ratio` overrides `min_chroma_retention` when readability requires trading chroma (e.g., `#0000ff` on `#353b45` reaches `>= 4.5:1`).
  - Verify boundary colors (`#ffffff` on dark, `#000000` on light, non-numeric inputs) return valid 24-bit RGB without NaN or contrast loss.
- **`tests/lua/panel_cursor_spec.lua`:**
  - Update the row-background brightness assertions from `0.10` to `0.05` and verify `AvaReviewPanelCursorLine.bg` matches `contrast.brighten_background(cursorline_bg, 0.05)` (strictly less bright than the old `0.10` setting).
  - Verify dark-theme `adjust_fragment_foregrounds` boosts `Normal` (default/white), `AvaReviewViewed`/`AvaReviewAdded` (green), `AvaReviewRemoved` (red), and `AvaReviewMuted` (muted grey) to `>= 4.5:1` with stronger contrast than the old 10% boost while preserving hue and chroma on bright/pastel greens.
  - Verify light-theme `adjust_fragment_foregrounds` (e.g., GitHub Light and Catppuccin Latte palettes) darkens foregrounds cleanly to `>= 4.5:1` against the light selection background.
  - Verify headless Neovim `panel_cursor.sync(panel)` applies the updated `AvaReviewPanelCursorLine` background and boosted fragment marks to BOTH the sidebar row and the inline overflow extension float, and sets `AvaReviewPanelTooltip`'s `bg` and `fg` to match the updated selection background and `boost_selection_foreground(Normal.fg, bright_bg)`.

### 5. Documentation Alignment

- `README.md`: update the sidebar selection description from 10% brighter / 10% contrast to 5% brighter in OKLab with boosted WCAG-AA-floored, hue- and chroma-preserving per-fragment contrast across dark and light colorschemes.
- `docs/architecture.md`: update the `ava-review.highlights` row (`increase_contrast` optional `min_ratio` and `min_chroma_retention`) and the `ava-review.views.panel` / `ava-review.views.panel_cursor` rows (5% OKLab row brightening and shared 30% / 4.5:1 contrast floor with chroma preservation across row, overflow extension, and tooltip).
- `docs/decisions.md`: add a concise decision entry documenting the sidebar selection brightness reduction (`0.10 -> 0.05`) and WCAG-AA-floored, chroma-preserving contrast boost.
