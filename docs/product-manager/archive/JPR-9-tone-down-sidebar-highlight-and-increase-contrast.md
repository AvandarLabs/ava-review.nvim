---
id: JPR-9
title: Tone down left sidebar row highlight brightness and increase text contrast
status: done
priority: none
assignee: jpsyx
labels: [enhancement]
estimate:
project:
milestone:
cycle:
parent:
github:
blocked_by: []
created: 2026-11-27
updated: 2026-12-03
---

# JPR-9: Tone down left sidebar row highlight brightness and increase text contrast

## Description

The active row highlight in the left sidebar (panel) is too bright, and the text on a highlighted row (especially green and white text, such as viewed checkmarks, added line counts, and normal filenames) looks washed out against the highlighted background.

Reduce the sidebar row highlight brightness by 5% and increase foreground contrast across all text fragments on the highlighted row so every color remains crisp and readable against the selection background.

## Acceptance criteria

- [ ] Left sidebar highlighted row background brightness is reduced by 5% relative to the current `BACKGROUND_BRIGHTEN` setting (`0.10` -> `0.05`, or equivalent brightness reduction in `panel_cursor.lua`).
- [ ] All text fragments on a highlighted sidebar row (including default/white text, green `JprViewed`/`JprAdded` text, and other semantic highlight groups) have noticeably stronger foreground-to-background contrast so none look washed out.
- [ ] Contrast adjustment works cleanly on both dark and light colorschemes (via `jpr.highlights.contrast`).
- [ ] Highlighted overflow extensions and tooltips stay visually consistent with the updated sidebar selection background and foreground contrast.
- [ ] Existing and new Lua specs in `tests/lua/panel_cursor_spec.lua` and `tests/lua/highlights_contrast_spec.lua` pass.

## Notes

### Pointers (as of 2026-11-27)

- `lua/jpr/views/panel_cursor.lua`: owns sidebar row selection styling, including `BACKGROUND_BRIGHTEN` (currently `0.10`), `CONTRAST_BOOST` (currently `0.10`), and `M.adjust_fragment_foregrounds`. Lower the highlight brightness by 5% and raise `CONTRAST_BOOST` (and/or enforce a minimum contrast floor) so green and white text do not wash out against the selected row background.
- `lua/jpr/highlights/contrast.lua`: implements `increase_contrast` and background-brightening OKLCH helpers used by `panel_cursor.lua`. Check how `increase_contrast` adjusts light/green foregrounds against a brightened background (e.g., whether lightness shifts saturate or need stronger step/target contrast).
- `lua/jpr/views/panel.lua` and `lua/jpr/render/panel.lua`: apply the base panel highlight groups (`JprViewed`, `JprAdded`, `JprRemoved`, `Normal`, etc.) that `panel_cursor.lua` splits into fragments and re-contrasts on the active line.
- `tests/lua/panel_cursor_spec.lua` and `tests/lua/highlights_contrast_spec.lua`: unit specs covering sidebar selection brightness and contrast math; update/add assertions here.

### Log

- 2026-11-27 created.
- 2026-12-03 closed: merged `jpsyx/feat/jpr-9-sidebar-highlight-contrast` into `main` (lowered sidebar highlight brightness by 5%, added WCAG AA min-contrast floor and chroma retention to `increase_contrast`, updated sidebar fragment/tooltip contrast, docs, tests, and archived walkthrough at `docs/code-walkthroughs/2026-12-03_jpr-9-sidebar-highlight-contrast.md`).
