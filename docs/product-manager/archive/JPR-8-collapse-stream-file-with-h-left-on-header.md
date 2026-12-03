---
id: JPR-8
title: Collapse expanded file in full diff stream with h or Left on file header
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

# JPR-8: Collapse expanded file in full diff stream with h or Left on file header

## Description

In the full diff stream view, viewed files are automatically collapsed as manual folds. Pressing `l` or `<Right>` on a collapsed file expands it (via Neovim's horizontal `foldopen` behavior), but once expanded there is no matching `h` / `<Left>` keybinding to collapse it back.

When the cursor is on a file's name/path header line in the stream view, pressing `h` or `<Left>` should collapse that file's diff fold. When the cursor is on any other line (inside file contents), `h` and `<Left>` should retain normal horizontal cursor movement.

## Acceptance criteria

- [ ] In the full diff stream view (both unified and split modes), pressing `h` or `<Left>` while the cursor is on an expanded file's header line (name/path line) collapses that file's diff.
- [ ] In split stream mode, collapsing via `h` or `<Left>` keeps both left and right panes synchronized (matching `toggle_fold`).
- [ ] Pressing `h` or `<Left>` on any line inside a file's diff contents (not the file header line) performs normal left cursor movement and does not collapse the file.
- [ ] Pressing `l` or `<Right>` on a collapsed file header line continues to expand it cleanly (and stays synchronized in split mode).
- [ ] Keyboard shortcuts cheatsheet (`lua/jpr/views/cheatsheet.lua`) and relevant docs reflect the new stream fold keybinding if documented there.
- [ ] Headless Neovim Lua specs cover collapsing on a file header line, preserving normal movement inside file contents, and split-pane synchronization.

## Notes

### Pointers (as of 2026-11-27)

- `lua/jpr/views/stream/navigation.lua`: defines stream buffer keymaps in `map_keys` (including `zo`, `zc`, `za`, and `<2-LeftMouse>`). Add `h` and `<Left>` mappings here that check whether the cursor is on a file header line (`layout.files` / file header rows) before calling `stream_mod.toggle_fold(session, "zc")`, falling back to normal `h` movement otherwise.
- `lua/jpr/views/stream/init.lua`: implements `M.toggle_fold(session, command)` (synchronizing manual folds across unified and split panes) and `M.set_folds(win, layout.folds)`. Check whether `l`/`<Right>` also needs explicit `toggle_fold(..., "zo")` handling in split mode so both panes expand together.
- `lua/jpr/render/stream.lua`: builds `layout.files` and `layout.folds` (currently only creates folds for `row.folded`, i.e., viewed files). Verify whether unviewed files also need fold ranges or if collapsing on header lines should apply only to viewed files or all files with body lines.
- `lua/jpr/views/cheatsheet.lua`: lists stream keyboard shortcuts; update if stream fold controls are documented there.
- `tests/lua/stream_view_spec/core.lua` and `tests/lua/stream_view_spec.lua`: headless Neovim specs for stream view interactions and folds; add red/green tests here.
- `docs/decisions.md`: read the "The stream's known limits" section for context on how stream folds are rebuilt on draw.

### Log

- 2026-11-27 created.
- 2026-12-03 closed: merged `jpsyx/feat/jpr-8-stream-header-collapse` into `main` (added manual fold ranges for all foldable stream files, `h`/`<Left>` collapse on file headers, synchronized `l`/`<Right>` expand across split panes, view-preserving `set_folds`, cheatsheet/docs/tests, archived walkthrough at `docs/code-walkthroughs/2026-12-03_jpr-8-stream-header-collapse.md`).
