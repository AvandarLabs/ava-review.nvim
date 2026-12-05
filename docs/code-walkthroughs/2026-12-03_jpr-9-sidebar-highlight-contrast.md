# Tone Down Left Sidebar Row Highlight Brightness and Increase Text Contrast

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>7</td><td>Insertions (+)</td><td>316</td></tr>
> <tr><td>Added</td><td>0</td><td>Deletions (-)</td><td>60</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+256</td></tr>
> </table>

</small>

## 1. Purpose

When a reviewer focuses the left diff sidebar panel in `ava-review.nvim` and moves across changed files with `j` and `k`, the plugin hides Neovim's block cursor and highlights the active row by brightening the theme's `CursorLine` background by 10% in OKLab<sup>G9</sup> and raising each text span's WCAG contrast<sup>G14</sup> by 10%. On dark colorschemes, that 10% background brightening produced a bright grey band that cut text contrast by 25% to 50% relative to an unselected row's `Normal` background, leaving pure white filenames unable to brighten further to recover lost contrast. Across both dark and light colorschemes, a flat 10% contrast boost left green viewed checkmarks, green added-line counts, default filenames, red deletion counts, and muted directory labels washed out.

This change:

- Guarantees at least WCAG AA<sup>G13</sup> (`4.5:1`) contrast for highlighted text while keeping colored icons and line counts saturated instead of bleaching them to white (§4).
- Halves the focused sidebar row's background brightening from 10% to 5% and applies the same text-contrast adjustment to the row, inline overflow extensions<sup>G8</sup>, and path tooltips<sup>G11</sup> (§5).

## 2. Background technical context

```text
lua/ava-review/
├── highlights/
│   ├── init.lua
│   └── contrast.lua       (changed)
└── views/
    ├── panel/
    └── panel_cursor/
        ├── init.lua       (changed)
        ├── fragments.lua  (changed)
        └── overflow.lua   (changed)
```

<small>

| Unit | What it is |
| --- | --- |
| `highlights/init.lua` | Defines `ava-review`'s UI highlight groups<sup>G7</sup> (`AvaReviewViewed`, `AvaReviewAdded`, `AvaReviewRemoved`, `AvaReviewMuted` linked to the active colorscheme), background-only diff tints (`AvaReviewDiffAdd`, `AvaReviewDiffDelete`), and 256-color terminal conversion (`rgb_to_cterm256`). Calls `highlights/contrast.lua` for diff-line text contrast and supplies `rgb_to_cterm256` to `views/panel_cursor/fragments.lua`. |
| `highlights/contrast.lua` | Pure color-math module that converts 24-bit RGB colors to and from OKLCH<sup>G10</sup>, measures WCAG 2.1 contrast ratios, brightens backgrounds, and adjusts foreground colors while keeping hue fixed. Called by `highlights/init.lua` (`adjust_fg_for_diff_bg`) for diff views and by `views/panel_cursor/fragments.lua` (`increase_contrast`) for the focused sidebar row. |
| `views/panel/` | Manages the collapsible left pull-request sidebar window and buffer, drawing the file-tree lines, per-row file or directory paths, and colored text ranges produced by the sidebar's pure renderer (`render/panel/`). Calls `views/panel_cursor/init.lua` whenever the sidebar redraws, closes, gains or loses focus, moves the cursor, scrolls, resizes, or reloads a colorscheme. |
| `views/panel_cursor/init.lua` | Entry point (`sync` and `clear`) for the focused sidebar row's highlight, hiding Neovim's block cursor while the sidebar has focus and restoring it on leave. Coordinates `fragments.lua` and `overflow.lua` on each sync and re-exports the pure row-splitting, contrast, and overflow helpers from `fragments.lua`. |
| `views/panel_cursor/fragments.lua` | Computes the focused row's brightened `AvaReviewPanelCursorLine` background from `CursorLine`, splits the row into colored text fragments<sup>G5</sup>, and boosts each fragment's foreground through `highlights/contrast.lua` before painting `AvaReviewPanelSelFg_*` extmarks<sup>G4</sup>. Also decides whether a row wider than the sidebar extends inline or opens a path tooltip<sup>G11</sup>. |
| `views/panel_cursor/overflow.lua` | Manages the floating window that reveals a focused file or directory name wider than the sidebar: either a single-line inline overflow extension<sup>G8</sup> overlaying the row or a borderless wrapped path tooltip<sup>G11</sup> (`AvaReviewPanelTooltip`) when the row exceeds the terminal width. Paints inline extensions with `AvaReviewPanelCursorLine` and the row's boosted fragments<sup>G5</sup> via `fragments.lua`, and calls `fragments.lua` to boost `Normal` foreground text for tooltips. |

</small>

## 3. Shape of the solution

This section connects the pure color math in `lua/ava-review/highlights/contrast.lua` to the sidebar cursor controller under `lua/ava-review/views/panel_cursor/`. Two strands work together: Strand 4 upgrades the text-contrast search so foreground colors reach WCAG AA<sup>G13</sup> without bleaching bright chromatic<sup>G3</sup> hues into white, and Strand 5 applies that upgraded search alongside a gentler 5% row-background brightening (down from 10%) across every focused sidebar surface (the active row, inline overflow extensions<sup>G8</sup>, and path tooltips<sup>G11</sup>; see §6 for the layout wireframe).

```mermaid
flowchart TD
  A["panel_cursor.sync runs on focus, cursor move,<br/>redraw, scroll, resize, or colorscheme reload"]
  B["fragments.apply_selection_background<br/>brightens CursorLine.bg by 5% in OKLab<br/>and defines AvaReviewPanelCursorLine"]
  C["fragments.build_line_fragments splits active row;<br/>adjust_fragment_foregrounds sends each span fg<br/>to boost_selection_foreground"]
  T["overflow.apply_tooltip_highlight reads Normal fg<br/>for paths wider than the terminal and calls<br/>boost_selection_foreground"]
  D["boost_selection_foreground calls<br/>contrast.increase_contrast (+30% boost,<br/>4.5:1 WCAG AA floor, 65% OKLCH chroma retention)"]
  E["Focused sidebar row paints boosted<br/>fragment extmarks over AvaReviewPanelCursorLine"]
  F["Inline overflow extension float reuses<br/>AvaReviewPanelCursorLine and the same boosted fragments"]
  G["Path tooltip float (AvaReviewPanelTooltip) paints<br/>boosted Normal fg over the same background"]
  A -->|"focused sidebar window"| B
  B -->|"selection background RGB"| C
  B -->|"selection background RGB"| T
  C -->|"each fragment fg + bg RGB"| D
  T -->|"Normal fg + bg RGB"| D
  D -->|"boosted fragments"| E
  D -->|"same boosted fragments"| F
  D -->|"boosted Normal fg"| G
```

> *All three focused sidebar surfaces (the active row, inline overflow extension<sup>G8</sup>, and path tooltip<sup>G11</sup>) consume one shared selection background (`AvaReviewPanelCursorLine`) and one shared text-contrast helper (`boost_selection_foreground`).*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **CursorLine.bg** | Background RGB color of Neovim's `CursorLine` highlight group<sup>G7</sup>. |
> | **AvaReviewPanelCursorLine** | Highlight group<sup>G7</sup> carrying the 5%-brightened background for the focused sidebar row and inline overflow extension<sup>G8</sup>. |
> | **AvaReviewPanelTooltip** | Highlight group<sup>G7</sup> carrying the shared background and boosted `Normal` foreground for wrapped path tooltips<sup>G11</sup>. |
> | **Normal** | Neovim's default editor text highlight group<sup>G7</sup>. |
> | **fg / bg** | Foreground (text) color and background color, as 24-bit RGB integers. |
> | **extmarks<sup>G4</sup>** | Neovim buffer decorations that paint boosted foreground colors onto byte spans of the active row. |

## 4. Raising highlighted text to WCAG AA (4.5:1) contrast without bleaching colored text to white

This strand explains how `lua/ava-review/highlights/contrast.lua` raises a foreground color's WCAG contrast<sup>G14</sup> against a highlighted row background to at least WCAG AA<sup>G13</sup> (`4.5:1`) while keeping hue fixed and preventing colored text from bleaching to white.

### 4.1 Searching OKLab lightness inside a chroma cap before falling back to unconstrained contrast

This subsection walks through the four steps inside `increase_contrast(foreground_rgb, background_rgb, boost, options)`. Scaling every foreground color's WCAG contrast<sup>G14</sup> ratio by a single percentage (`boost`, such as `0.30` for `+30%`) fails at both ends of a colorscheme's palette: it still leaves low-contrast muted greys and light-theme greens below WCAG AA<sup>G13</sup> (`4.5:1`) [1], while pushing already-light chromatic<sup>G3</sup> greens (such as Neovim's default dark `#b3f6c0` or Dracula's `#50fa7b`) near maximum OKLab<sup>G9</sup> lightness (`L = 1`, white), where the sRGB gamut narrows to zero chroma<sup>G2</sup> and gamut clamping<sup>G6</sup> bleaches green text into pure white. Instead of one unconstrained pass, `increase_contrast` splits the search into a chroma-preserving pass and an unconstrained readability fallback, so chromatic highlights stay saturated once readable while readability always overrides chroma below the requested minimum contrast floor.

```mermaid
flowchart TD
  A["Step 1: Validate numeric RGB inputs,<br/>parse floor_ratio and chroma_retention,<br/>set target_ratio = min(21, max(original_ratio * (1 + boost), floor_ratio))"]
  B{"target_ratio > original_ratio?"}
  C["Return foreground_rgb unchanged"]
  D{"chroma_retention set and<br/>foreground chroma > 0.025?"}
  E["Step 2: 18-step OKLab lightness search<br/>keeping clamped_chroma >= chroma * chroma_retention"]
  F{"Step 3: Reached target_ratio,<br/>floor_ratio <= 0, OR >= floor_ratio?"}
  G["Return preserved_rgb<br/>with hue and chroma intact"]
  H["Step 4: Unconstrained lightness search<br/>targeting floor_ratio (flips direction<br/>across background lightness if needed)"]
  I["Step 4: Unconstrained lightness search<br/>targeting target_ratio (flips direction<br/>across background lightness if needed)"]
  A --> B
  B -->|"no"| C
  B -->|"yes"| D
  D -->|"yes (chromatic)"| E
  D -->|"no (achromatic or no retention)"| I
  E --> F
  F -->|"yes"| G
  F -->|"no (below floor_ratio)"| H
```

> *Chromatic<sup>G3</sup> foreground colors try the chroma<sup>G2</sup>-preserving lightness search first and fall back to unconstrained search only when they cannot reach the minimum contrast floor; achromatic<sup>G1</sup> text and callers without chroma retention go straight to unconstrained search.*
>
> **Diagram key**
>
> | | |
> | --- | --- |
> | **original_ratio** | WCAG 2.1 contrast ratio<sup>G14</sup> of `foreground_rgb` against `background_rgb` before adjustment. |
> | **floor_ratio** | Normalized `options.min_ratio` contrast floor (`4.5` for sidebar rows), or `0` when omitted. |
> | **target_ratio** | Desired contrast ratio: the larger of `original_ratio * (1 + boost)` and `floor_ratio`, capped at `21`. |
> | **chroma_retention** | Minimum share of original OKLCH<sup>G10</sup> chroma<sup>G2</sup> to keep (`0.65` for sidebar rows), or `nil` when omitted. |
> | **clamped_chroma** | OKLCH<sup>G10</sup> chroma<sup>G2</sup> remaining after clamping a candidate color into the 24-bit sRGB gamut. |
> | **preserved_rgb** | Highest-contrast candidate found inside the chroma<sup>G2</sup>-retention boundary in Step 2. |

#### Step 1. `get_contrast_bounds_from_options`

`increase_contrast` first calls `get_contrast_bounds_from_options(options)` to normalize the optional fourth argument into `(floor_ratio, chroma_retention)`: positive `options.min_ratio` values are capped at `21` (the maximum possible WCAG 2.1 contrast ratio<sup>G14</sup>, black against white) while non-positive or missing values become `0`; positive `options.min_chroma_retention` values are capped at `1` while non-positive or missing values become `nil` (disabling chroma<sup>G2</sup> retention). When `options` is omitted or not a table, it produces `(0, nil)` so existing 3-argument calls behave identically to before. `increase_contrast` then computes `target_ratio = math.min(21, math.max(original_ratio * (1 + boost), floor_ratio))`, returns `foreground_rgb` immediately if `target_ratio <= original_ratio + 1e-4`, converts both colors to OKLCH<sup>G10</sup>, and sets the primary search direction `should_lighten = lightness >= background_lightness` (lighten when the foreground is at least as light as the background, darken when it is darker). Without bounds normalization, a caller passing `min_ratio > 21` or `min_chroma_retention > 1` could request an unreachable contrast target or reject the starting color itself; this step runs first because early exit and every later search depend on `floor_ratio`, `chroma_retention`, `target_ratio`, and `should_lighten`.

#### Step 2. `search_contrast_along_lightness` with `min_chroma`

**File: `lua/ava-review/highlights/contrast.lua`**

```lua {6-7,15-25}
local function search_contrast_along_lightness(search_context, target_ratio, should_lighten, min_chroma)
    local lightness = search_context.lightness
    local chroma = search_context.chroma
    local hue = search_context.hue
    local background_rgb = search_context.background_rgb
    local near = should_lighten and math.max(lightness, search_context.background_lightness)
        or math.min(lightness, search_context.background_lightness)
    local extreme_lightness = should_lighten and 1 or 0
    local far = extreme_lightness
    local best_rgb = select(1, M.oklch_to_rgb_clamped(lightness, chroma, hue))
    local best_ratio = M.contrast_ratio(best_rgb, background_rgb)
    for _ = 1, 18 do
        local mid_lightness = (near + far) * 0.5
        local candidate, clamped_chroma = M.oklch_to_rgb_clamped(mid_lightness, chroma, hue)
        local ratio = M.contrast_ratio(candidate, background_rgb)
        local has_enough_chroma = min_chroma == nil or clamped_chroma >= min_chroma
        if has_enough_chroma and ratio >= target_ratio - 1e-4 then
            best_rgb, best_ratio, far = candidate, ratio, mid_lightness
        elseif not has_enough_chroma then
            far = mid_lightness
        else
            if ratio > best_ratio then
                best_rgb, best_ratio = candidate, ratio
            end
            near = mid_lightness
        end
    end
    ...
end
```

When `chroma_retention` is set and the foreground is chromatic<sup>G3</sup> (`chroma > CHROMATIC_CHROMA_FLOOR`, `0.025`), `increase_contrast` runs an 18-step binary search along OKLab<sup>G9</sup> lightness (`L`) away from `background_lightness` while rejecting any midpoint whose gamut-clamped<sup>G6</sup> chroma<sup>G2</sup> drops below `chroma * chroma_retention`, passing `(preserved_rgb, preserved_ratio)` to Step 3. Achromatic<sup>G1</sup> colors (`chroma <= 0.025`, such as grey or off-white filenames) deliberately skip Step 2 because they have no meaningful saturation to preserve and should be free to move all the way to pure white or pure black. In OKLCH<sup>G10</sup> [2], the sRGB gamut slice at fixed hue is convex, bounded by `(L = 0, C = 0)`, `(L = 1, C = 0)`, and the single lightness where that hue reaches peak saturation (the hue cusp); because the starting color `(lightness, chroma)` is already inside that convex slice (and `near` equals `lightness` in the primary direction), moving lightness toward `L = 1` or `L = 0` can never re-enter the gamut after exiting it, so `clamped_chroma` stays at `chroma` and then falls monotonically toward zero. Pulling `far` inward whenever `has_enough_chroma` is false therefore narrows directly onto either the smallest lightness meeting `target_ratio` or the highest contrast reachable inside the chroma boundary. Initializing `near` to `max(lightness, background_lightness)` when lightening (or `min` when darkening) keeps contrast monotonic across `[near, far]` even when Step 4 later flips across `background_lightness`. Step 2 depends on Step 1's parsed `chroma_retention`, `target_ratio`, and `should_lighten`, and runs before Step 4 so bright greens stay green instead of bleaching to pure white.

#### Step 3. `increase_contrast` chroma-preservation check

**File: `lua/ava-review/highlights/contrast.lua`**

```lua {3-9}
function M.increase_contrast(foreground_rgb, background_rgb, boost, options)
    ...
    if chroma_retention and chroma > CHROMATIC_CHROMA_FLOOR then
        local preserved_rgb, preserved_ratio =
            search_contrast_along_lightness(search_context, target_ratio, should_lighten, chroma * chroma_retention)
        if preserved_ratio >= target_ratio - 1e-3 or floor_ratio <= 0 or preserved_ratio >= floor_ratio - 1e-3 then
            return preserved_rgb
        end
        return search_unconstrained_contrast(search_context, floor_ratio, should_lighten)
    end
    return search_unconstrained_contrast(search_context, target_ratio, should_lighten)
end
```

If Step 2's `preserved_ratio` reaches `target_ratio`, already satisfies `floor_ratio`, or has no floor requested (`floor_ratio <= 0`), `increase_contrast` returns `preserved_rgb` immediately; only when `preserved_ratio` remains below `floor_ratio` does it pass `floor_ratio` to Step 4. Without the early return, already-readable bright greens would fall through to Step 4 and bleach toward white; without the fallback, dark saturated colors that cannot reach `4.5:1` inside the chroma<sup>G2</sup> cap would stay unreadable. Passing `floor_ratio` rather than `target_ratio` into Step 4 limits chroma loss so a dark saturated blue or red sacrifices only the chroma needed to reach WCAG AA<sup>G13</sup> (`4.5:1`) instead of bleaching further to chase the extra percentage boost.

#### Step 4. `search_unconstrained_contrast`

`search_unconstrained_contrast` handles three inputs: achromatic<sup>G1</sup> foregrounds (`chroma <= 0.025`) and callers that omit `min_chroma_retention` (including 3-argument callers and `{ min_ratio = ... }`-only callers), both targeting `target_ratio`; and low-contrast chromatic<sup>G3</sup> colors that missed `floor_ratio` in Step 2, which target `floor_ratio`. It calls `search_contrast_along_lightness` with `min_chroma = nil` in the primary direction (`should_lighten`). Because 18 binary-search midpoints approach `1` or `0` without ever evaluating the exact boundary, `search_contrast_along_lightness` explicitly tests the exact `L = 1` (`#ffffff`) or `L = 0` (`#000000`) endpoint whenever `min_chroma == nil`. If the primary direction cannot reach its target (for example, lightening mid-grey `#808080` on `#808080` caps at `3.95:1`), `search_unconstrained_contrast` searches `not should_lighten` and returns whichever direction achieves higher WCAG contrast<sup>G14</sup>; without this flip, mid-tone backgrounds could fail to reach `4.5:1`.

### 4.2 Worked examples tracing dark, light, vivid, and mid-tone foreground/background pairs

This subsection traces eight foreground/background color pairs through Steps 1 to 4 with `boost = 0.30` and `options = { min_ratio = 4.5, min_chroma_retention = 0.65 }`, listing each color's OKLCH<sup>G10</sup> lightness (`L`) and chroma<sup>G2</sup> (`C`) alongside its WCAG contrast<sup>G14</sup> ratio.

| Input case | Source RGB (OKLCH L, C) | Selection background RGB | Raw contrast | Path taken | Output RGB (OKLCH L, C) | Output contrast |
| --- | --- | --- | --- | --- | --- | --- |
| OneDark `AvaReviewViewed` green | `#98c379` (`0.77`, `0.11`) | `#353b45` | `5.59:1` | Step 2 hits `+30%` target (`7.27:1`) inside chroma<sup>G2</sup> cap | `#b0dd91` (`0.85`, `0.11`) | `7.30:1` |
| Neovim default dark `AvaReviewViewed` | `#b3f6c0` (`0.91`, `0.10`) | `#35373c` | `9.56:1` | Step 2 caps at `65%` chroma<sup>G2</sup>; Step 3 accepts (`10.85 >= 4.5`) | `#d4ffdb` (`0.96`, `0.07`) | `10.85:1` |
| Dracula vivid green | `#50fa7b` (`0.87`, `0.22`) | `#4c4f62` | `5.88:1` | Step 2 caps at `65%` chroma<sup>G2</sup>; Step 3 accepts (`6.68 >= 4.5`) | `#9fffae` (`0.92`, `0.14`) | `6.68:1` |
| Pure blue on dark selection background | `#0000ff` (`0.45`, `0.31`) | `#353b45` | `1.31:1` | Step 2 misses `4.5:1`; Step 4 targets `floor_ratio = 4.5` | `#77a2ff` (`0.72`, `0.14`) | `4.51:1` |
| OneDark `AvaReviewMuted` | `#5c6370` (`0.50`, `0.02`) | `#353b45` | `1.86:1` | Achromatic<sup>G1</sup> (`C <= 0.025`); Step 4 lifts to `4.5:1` floor | `#9da4b2` (`0.72`, `0.02`) | `4.50:1` |
| Neovim default dark `Normal` | `#e0e2ea` (`0.91`, `0.01`) | `#35373c` | `9.21:1` | Achromatic<sup>G1</sup>; Step 4 hits pure white endpoint | `#ffffff` (`1.00`, `0.00`) | `11.91:1` |
| Mid-grey on mid-grey | `#808080` (`0.60`, `0.00`) | `#808080` | `1.00:1` | Tie (`L = 0.60 >= 0.60`) tries lightening first and caps at `3.95:1`; Step 4 flips to darken | `#171717` (`0.20`, `0.00`) | `4.54:1` |
| Catppuccin Latte green | `#40a02b` (`0.63`, `0.18`) | `#dee2ea` | `2.57:1` | Step 2 darkens to `4.5:1` floor while keeping `89%` chroma<sup>G2</sup> | `#1d7400` (`0.49`, `0.16`) | `4.56:1` |

### 4.3 Why Step 4 guarantees WCAG AA (4.5:1) contrast on every 24-bit sRGB background

This guarantee lets the sidebar request `min_ratio = 4.5` without per-theme lookup tables or special cases. Under the WCAG 2.1 contrast ratio<sup>G14</sup> formula `(Y_lighter + 0.05) / (Y_darker + 0.05)` [1] (where `Y` is linear relative luminance<sup>G12</sup> from `0` for black to `1` for white, distinct from OKLab<sup>G9</sup> perceptual lightness `L`), multiplying the contrast of pure white (`Y = 1`) against any background luminance `Y_bg` by the contrast of `Y_bg` against pure black (`Y = 0`) cancels `(Y_bg + 0.05)` and yields `1.05 / 0.05 = 21`. Because the geometric mean of two positive numbers cannot exceed their maximum, `max(contrast(white, bg), contrast(black, bg)) >= sqrt(21) ~ 4.583 > 4.5` holds for every 24-bit sRGB background against either pure white or pure black. Because Step 4 tests both OKLab lightness directions and checks the exact `L = 1` (`#ffffff`) and `L = 0` (`#000000`) endpoints, `min_ratio = 4.5` is achievable on dark, light, and mid-tone backgrounds alike.

### 4.4 Why 3-argument calls to `increase_contrast` preserve their previous behavior

This guarantee keeps existing specs and any callers invoking `contrast.increase_contrast(foreground_rgb, background_rgb, boost)` without an `options` table unchanged. When `options` is omitted, Step 1's `get_contrast_bounds_from_options` returns `floor_ratio = 0` and `chroma_retention = nil`. A zero or negative `boost` returns `foreground_rgb` unchanged, `target_ratio` equals `min(21, original_ratio * (1 + boost))`, and Steps 2 and 3 are skipped so Step 4's `search_unconstrained_contrast` runs the same 18-step primary-then-opposite lightness search as before.

## 5. Applying the gentler 5% row background and shared text-contrast helper across focused sidebar surfaces

This strand wires the upgraded `increase_contrast` helper into `lua/ava-review/views/panel_cursor/fragments.lua`, `lua/ava-review/views/panel_cursor/overflow.lua`, and `lua/ava-review/views/panel_cursor/init.lua` so the focused sidebar row, its inline overflow extension<sup>G8</sup>, and its path tooltip<sup>G11</sup> share one 5%-brightened background and one text-contrast calculation.

### 5.1 Halving the focused sidebar row's OKLab background brightening from 10% to 5%

This first half of Strand 5 tones down the focused row's background highlight. `fragments.apply_selection_background` computes `AvaReviewPanelCursorLine` from `CursorLine.bg` (falling back via `fragments.get_cursorline_bg()` to `Normal.bg`, or to `#f0f0f0` on light themes and `#1e1e1e` on dark themes) using `contrast.brighten_background(..., BACKGROUND_BRIGHTEN)`, where lowering `BACKGROUND_BRIGHTEN` from `0.10` to `0.05` halves the OKLab<sup>G9</sup> lightening step toward white.

**File: `lua/ava-review/views/panel_cursor/fragments.lua`**

```lua {1}
local BACKGROUND_BRIGHTEN = 0.05
local CONTRAST_BOOST = 0.30
local MIN_CONTRAST_RATIO = 4.5
local MIN_CHROMA_RETENTION = 0.65
local SELECTION_CONTRAST_OPTIONS = {
    min_ratio = MIN_CONTRAST_RATIO,
    min_chroma_retention = MIN_CHROMA_RETENTION,
}
```

On dark themes, halving the background brightening step matters most for pure white or near-white filenames (`#ffffff`, `#f8f8f2`, `#e6edf3`) that already sit at or near OKLab<sup>G9</sup> `L = 1` and cannot lighten further. On OneDark (`CursorLine = #2c323c`), pure white contrast rises from `9.83:1` over the previous 10%-brightened `#3d444e` to `11.27:1` over the new 5%-brightened `#353b45` (a 14.6% contrast gain from halving the background brightening alone). On light themes (such as GitHub Light `CursorLine #eaeef2 -> #ebeff3` or Neovim default light `CursorLine #c4c6cd -> #c7c9d0`), the 5% brightening step keeps the active row slightly closer to `CursorLine` instead of fading toward a white `Normal.bg`.

### 5.2 Sharing one foreground-contrast helper across sidebar row spans, inline overflow extensions, and path tooltips

This second half of Strand 5 keeps the focused row and both overflow floats visually aligned by consolidating text-contrast adjustment into one helper. Defining separate contrast constants in `fragments.lua` and `overflow.lua` risks a color mismatch between the active sidebar row and the `AvaReviewPanelTooltip` float shown when a file path is wider than the terminal. `fragments.lua` therefore exports `boost_selection_foreground(foreground_rgb, background_rgb)` (using `CONTRAST_BOOST = 0.30` and `SELECTION_CONTRAST_OPTIONS` from §5.1, and re-exported on `lua/ava-review/views/panel_cursor/init.lua`), while `overflow.lua` drops its direct `ava-review.highlights.contrast` import and calls `fragments_mod.boost_selection_foreground` instead:

**File: `lua/ava-review/views/panel_cursor/fragments.lua`**

```lua {1-6,13-16}
function M.boost_selection_foreground(foreground_rgb, background_rgb)
    if type(foreground_rgb) ~= "number" or type(background_rgb) ~= "number" then
        return nil
    end
    return contrast.increase_contrast(foreground_rgb, background_rgb, CONTRAST_BOOST, SELECTION_CONTRAST_OPTIONS)
end

function M.adjust_fragment_foregrounds(fragments, fg_by_group, background_rgb)
    local adjusted = {}
    for _, fragment in ipairs(fragments or {}) do
        ...
        local foreground = type(fg_by_group) == "table" and fg_by_group[fragment.group] or nil
        local boosted_foreground = M.boost_selection_foreground(foreground, background_rgb)
        if type(boosted_foreground) == "number" then
            next_fragment.fg = boosted_foreground
        end
        adjusted[#adjusted + 1] = next_fragment
    end
    return adjusted
end
```

**File: `lua/ava-review/views/panel_cursor/overflow.lua`**

```lua {3}
local function apply_tooltip_highlight(background)
    local normal_fg = fragments_mod.get_highlight_foreground("Normal")
    local foreground = fragments_mod.boost_selection_foreground(normal_fg, background)
    local spec = { bg = background, ctermbg = fragments_mod.cterm_color(background) }
    ...
    vim.api.nvim_set_hl(0, "AvaReviewPanelTooltip", spec)
end
```

Because `panel_cursor/init.lua` computes one `background` from `apply_selection_background` and one `fragments` array from `adjust_fragment_foregrounds`, then passes both into `overflow.show`, all three focused sidebar surfaces stay aligned: `panel_cursor` paints the boosted `fragments` as extmarks<sup>G4</sup> over `AvaReviewPanelCursorLine` on the sidebar buffer row, the inline overflow extension<sup>G8</sup> float remaps its window background (`winhighlight`) to `AvaReviewPanelCursorLine` and paints those same `fragments`, and `AvaReviewPanelTooltip` paints `Normal`'s foreground color boosted by `boost_selection_foreground` over that same `background`.

## 6. Interface changes

This section summarizes the user-visible appearance change in the focused left PR sidebar across dark and light colorschemes. Live terminal screenshots are blocked because no GUI terminal capture host is available in this headless session, so the table and ASCII wireframe below capture the changed surfaces.

| Colorscheme & element | Before (10% bg brighten, 10% fg boost) | Now (5% bg brighten, 30% boost, 4.5:1 floor, 65% chroma) |
| --- | --- | --- |
| OneDark selection background (`CursorLine` `#2c323c`) | `#3d444e` (OKLab<sup>G9</sup> `L = 0.384`) | `#353b45` (OKLab<sup>G9</sup> `L = 0.351`) |
| OneDark `Normal` filename (`#abb2bf`) | `#b3bbc8` (`5.09:1`) | `#c3cbd8` (`6.90:1`) |
| OneDark `AvaReviewViewed` / `AvaReviewAdded` (`#98c379`) | `#a1cc81` (`5.37:1`) | `#b0dd91` (`7.30:1`, chroma<sup>G2</sup> `0.11` intact) |
| OneDark `AvaReviewRemoved` (`#e06c75`) | `#e9747c` (`3.40:1`) | `#f8828a` (`4.59:1`) |
| OneDark `AvaReviewMuted` directory (`#5c6370`) | `#626a77` (`1.80:1`) | `#9da4b2` (`4.50:1`) |
| Neovim default dark `AvaReviewViewed` (`#b3f6c0`) | `#c4ffcf` (`9.17:1` over `#3e4045`) | `#d4ffdb` (`10.85:1` over `#35373c`, stays green) |
| GitHub Light `AvaReviewViewed` (`#1a7f37`) | `#0e7831` (`4.89:1` over `#ecf0f4`) | `#006c28` (`5.72:1` over `#ebeff3`) |
| Catppuccin Latte `AvaReviewViewed` (`#40a02b`) | `#389821` (`2.87:1` over `#dfe3eb`) | `#1d7400` (`4.56:1` over `#dee2ea`) |

```text
+-----------------------------------+------------------------------------------+
| Left PR Sidebar (focused)         | Main editor pane                         |
|                                   |                                          |
|   ▾ lua/ava-review/views/                |  (5% bg brighten + >=4.5:1 boosted fg)   |
| > ✓ panel_cursor.lua  +42 -12     |  [1] Active row: AvaReviewPanelCursorLine bg   |
|                                   |      + AvaReviewPanelSelFg_* extmarks per span |
| > ✓ very_long_changed_filename_that_spills_past_the_sidebar.lua  +18 -3      |
|                                   |  [2] Inline extension float overlays row |
|                                   |      using AvaReviewPanelCursorLine + row marks|
| > ✓ deeply/nested/...             +------------------------------------+     |
|                                   |  src/very/long/path/that/exceeds/  |     |
|                                   |  the/screen/width/file.lua         |     |
|                                   +------------------------------------+     |
|                                      [3] Path tooltip (AvaReviewPanelTooltip):     |
|                                          same 5% bg + boosted Normal fg      |
+-----------------------------------+------------------------------------------+
Key: ">" is a wireframe marker for the focused row (not drawn on screen; block cursor is concealed while sidebar has focus).
[1] Active sidebar row   [2] Inline overflow extension float   [3] Path tooltip float
```

## 7. Decisions

- **Halve the focused sidebar row's OKLab<sup>G9</sup> background brightening from 10% to 5% (`BACKGROUND_BRIGHTEN = 0.05`) instead of keeping 10% and raising text contrast alone.** Keeping 10% leaves the selection row overly bright on dark themes and gives pure white text (`#ffffff`, already at OKLab `L = 1`) zero room to recover contrast; halving the step restores 14.6% contrast for white text on OneDark immediately while keeping the row distinct from `CursorLine`. Reverse or tune if reviewers on dark themes with low-contrast `CursorLine` report that 5% brightening is hard to spot.
- **Add an optional WCAG contrast<sup>G14</sup> floor (`min_ratio = 4.5`) and chroma<sup>G2</sup>-retention cap (`min_chroma_retention = 0.65`) to `contrast.increase_contrast` instead of raising the contrast boost percentage alone or reusing the diff-view helper `contrast.adjust_fg_for_diff_bg`.** Raising `CONTRAST_BOOST` alone leaves low-contrast muted and light-theme sidebar fragments<sup>G5</sup> below WCAG AA<sup>G13</sup> while bleaching pastel or vivid greens (`#b3f6c0`, `#50fa7b`) into `#ffffff`, whereas `adjust_fg_for_diff_bg` is tailored to chromatic<sup>G3</sup> green/red diff tints and caps `Normal` lightness below pure white or black. Reverse if Neovim introduces native foreground contrast blending or reviewers request user-configurable contrast knobs in `setup()`.
- **Share one sidebar text-contrast helper (`boost_selection_foreground` in `lua/ava-review/views/panel_cursor/fragments.lua`) across rows and path tooltips<sup>G11</sup> instead of maintaining duplicate contrast constants in `fragments.lua` and `overflow.lua`.** Duplicating contrast constants across both modules risks a color mismatch between the active sidebar row and `AvaReviewPanelTooltip` whenever contrast settings change. Reverse only if path tooltips intentionally adopt a different contrast target from sidebar rows.

## 8. Deliberately not handled

- **Diff line background tints and diff syntax-text contrast (`AvaReviewDiffAdd`, `AvaReviewDiffDelete`, `contrast.adjust_fg_for_diff_bg`):** Diff views use a separate background-tint and same-hue lightness-adjustment algorithm outside sidebar selection and are intentionally unchanged.
- **User configuration knobs in `setup()`:** The sidebar row brightening step (`BACKGROUND_BRIGHTEN`), contrast boost (`CONTRAST_BOOST`), minimum contrast ratio (`MIN_CONTRAST_RATIO`), and chroma<sup>G2</sup>-retention floor (`MIN_CHROMA_RETENTION`) remain internal defaults rather than new `setup()` options or `:AvaReview` commands.
- **Highlight groups<sup>G7</sup> without a numeric foreground color (such as unset `Normal.fg` in non-truecolor terminals):** Sidebar fragments<sup>G5</sup> and tooltips whose highlight group resolves to no numeric `fg` continue to receive no foreground override so the plugin does not invent a color against an unknown terminal default foreground.

## 9. Sources

[1] W3C Web Accessibility Initiative, "Web Content Accessibility Guidelines (WCAG) 2.1 - Contrast (Minimum) and Relative Luminance", 2018. https://www.w3.org/TR/WCAG21/#contrast-minimum

[2] B. Ottosson, "A perceptual color space for image processing (OKLab)", 2020. https://bottosson.github.io/posts/oklab/

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. From the repository root, run the focused contrast and sidebar cursor Lua specs, followed by the full repository check:

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/highlights_contrast_spec.lua
   nvim --headless -u NONE -i NONE -l tests/lua/panel_cursor_spec.lua
   just check
   ```

   Both focused specs print `highlights_contrast_spec: ok` and `panel_cursor_spec: ok`, and `just check` exits `0`.

2. Start Neovim with a dark colorscheme (for example your default dark theme, or `:set background=dark | colorscheme default`) inside this repository and open a review session with `:AvaReview local` or `:AvaReview open`.

3. Focus the left diff sidebar panel and move up and down across viewed files (green `✓`), added/removed stats (`+N` / `-M`), normal filenames, and directory rows with `j` and `k`.
   - **Before this change:** the active row background appeared overly bright grey and green checkmarks, `+N` counts, white filenames, and muted directory rows looked washed out against the selection bar.
   - **Now:** the row background is noticeably softer (5% OKLab<sup>G9</sup> brightening instead of 10%), white filenames stay crisp, green checkmarks and `+N` counts stay vibrant green without bleaching to white, and muted directories remain legible.

4. Highlight a file row whose filename is wider than the sidebar so the inline overflow extension<sup>G8</sup> float opens past the sidebar, then narrow the Neovim window until a long path triggers the borderless path tooltip<sup>G11</sup> (`AvaReviewPanelTooltip`). Confirm both floats share the same toned-down selection background and boosted foreground contrast as the sidebar row.

5. Switch to a light colorscheme (`:set background=light`, or a light theme such as Catppuccin Latte or GitHub Light) while the sidebar is open. Move across viewed files and directories with `j` and `k` and confirm every foreground fragment<sup>G5</sup> darkens cleanly to high readability against the light selection background.

6. Press `Ctrl-w l` to move focus out of the sidebar and confirm the block cursor, original row background, and original fragment<sup>G5</sup> colors restore cleanly.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Achromatic | A neutral or near-grey color with almost no hue or saturation (OKLCH<sup>G10</sup> chroma<sup>G2</sup> at or below `0.025`, `CHROMATIC_CHROMA_FLOOR` in `contrast.lua`), such as white filenames or grey directory labels. Neutral text skips the chroma-preserving pass so it can move all the way to pure white or pure black. |
| **G2** Chroma | How vivid or saturated a color appears in OKLCH<sup>G10</sup>, from `0` for pure grey up to roughly `0.3` for intense sRGB colors. Keeping chroma high prevents colored sidebar indicators like green checkmarks from washing out into white when lightened. |
| **G3** Chromatic | A color with visible hue and saturation (OKLCH<sup>G10</sup> chroma<sup>G2</sup> above `0.025` in `contrast.lua`), such as green viewed checkmarks or red deletion counts. Unlike achromatic<sup>G1</sup> text, chromatic highlights try the chroma-preserving lightness pass first so they stay recognizably colored. |
| **G4** Extmark | A Neovim buffer decoration attached to a byte range on a line. When the left sidebar has focus, `ava-review.nvim` paints extmarks (`AvaReviewPanelSelFg_*`) over each text fragment<sup>G5</sup> on the active row to override its foreground color without editing the buffer text. |
| **G5** Fragment | One contiguous run of characters on a focused sidebar row that shares a single Neovim highlight group<sup>G7</sup>, such as a green viewed checkmark, a filename, or a `+N` added-line count. Each fragment's foreground color is contrast-adjusted independently against the highlighted row background. |
| **G6** Gamut clamping (gamut-clamped) | Reducing a color's OKLCH<sup>G10</sup> chroma<sup>G2</sup> at fixed hue and lightness until its red, green, and blue channels fit inside the 24-bit sRGB range that terminals can display (`oklch_to_rgb_clamped`). Pushing a vivid color near pure white or black forces heavy gamut clamping, which bleaches it toward grey or white. |
| **G7** Highlight group | A named Neovim styling entry (such as `Normal`, `CursorLine`, `AvaReviewViewed`, or `AvaReviewPanelCursorLine`) that defines foreground, background, and text attributes for buffer cells or windows. |
| **G8** Inline overflow extension (overflow extension, inline extension) | A borderless, single-line floating window that overlays the focused sidebar row and spills past the sidebar's right edge when a file or directory name is too wide for the sidebar but still fits inside the terminal. It reuses `AvaReviewPanelCursorLine` and the active row's boosted fragments<sup>G5</sup>. |
| **G9** OKLab | A perceptual color space designed so equal numeric steps along its lightness axis (`L`, from `0` for black to `1` for white) look evenly spaced to the human eye. `ava-review.nvim` uses OKLab lightness to brighten the sidebar row background and search for higher-contrast text colors. |
| **G10** OKLCH | The cylindrical (polar) coordinate form of OKLab<sup>G9</sup>, separating each color into lightness (`L`), chroma<sup>G2</sup> (`C`), and hue (`h`). Working in OKLCH lets `contrast.lua` adjust lightness for readability while holding hue constant and tracking how much chroma survives gamut clamping<sup>G6</sup>. |
| **G11** Path tooltip (tooltip) | A borderless floating window (`AvaReviewPanelTooltip`) that displays a focused file or directory's full wrapped path when the row is too wide to fit on screen as an inline overflow extension<sup>G8</sup>. It shares the focused row's selection background and boosts `Normal`'s foreground color through the same contrast helper. |
| **G12** Relative luminance (luminance) | The linear perceived brightness of a color on a scale from `0` (pure black) to `1` (pure white), defined by WCAG 2.1 (`relative_luminance` in `contrast.lua`) to calculate contrast ratios. Unlike OKLab<sup>G9</sup> lightness `L`, relative luminance is linear rather than perceptually uniform. |
| **G13** WCAG AA | The Web Content Accessibility Guidelines 2.1 Level AA legibility threshold for normal-sized text, requiring at least a `4.5:1` contrast ratio between foreground text and its background (`MIN_CONTRAST_RATIO = 4.5` in `fragments.lua`). |
| **G14** WCAG contrast (WCAG 2.1 contrast ratio) | A readability score from `1:1` (identical colors) to `21:1` (black on white) computed from two colors' relative luminance<sup>G12</sup> as `(Y_lighter + 0.05) / (Y_darker + 0.05)` (`contrast_ratio` in `contrast.lua`). Higher values mean sharper text legibility against a background. |

</small>
