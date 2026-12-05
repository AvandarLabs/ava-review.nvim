# Smart Review Layout Reset Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `<C-w>=` (and `:AvaReview reset-layout` / `<Plug>(ava-review-reset-layout)`) reset visible Jpr review panels to their configured dimensions for the current topology while equalizing middle editor splits, and pass straight through to native `<C-w>=` outside review tabs.

**Architecture:** Extend `ava-review.agent.window` with a pure horizontal-height helper and window tag, add `ava-review.views.layout.reset(session)` to force-restore side panel sizes and run `:wincmd =` across middle editor splits under a `layout_reconciling` guard, and wire `:AvaReview reset-layout`, `<Plug>(ava-review-reset-layout)`, a global tab-aware `keys.reset_layout = "<C-w>="` mapping, cheatsheet entry, and docs.

**Tech Stack:** Lua (Neovim 0.11+ plugin), headless Neovim Lua specs (`./scripts/test-lua.sh`), `just check`.

**Spec:** `docs/superpowers/specs/2026-12-03-smart-layout-reset-design.md`

## Global Constraints

- Lua frontend only: do not modify any Rust crate (`crates/`) or JSON-RPC protocol.
- Keep `compute_layout_widths` (in `lua/ava-review/views/layout.lua`) and `get_horizontal_height` (in `lua/ava-review/agent/window.lua`) pure (no Neovim window mutations).
- Keep every Lua function short (`<= 45` lines) and avoid em dashes in comments, UI copy, and docs.
- Register `:AvaReview reset-layout` in `lua/ava-review/commands/schema/init.lua` with human-readable label `"Reset Layout"`, concise 1-sentence help text, and `requires_session = true` (executable in `[read-only]` sessions too).
- Keep `<C-w>=` Normal-mode only (`"n"`), never Terminal mode (`"t"`).
- Update `README.md`, `docs/architecture.md`, and `lua/ava-review/views/cheatsheet.lua` in the same branch.

## Review Focus

- **Non-review tab `<C-w>=` pass-through and user mapping safety:** Pressing `<C-w>=` outside a review tab must run native Neovim equalization with zero recursion, and disabling or remapping `keys.reset_layout` must never delete an unrelated user `<C-w>=` mapping. (Pinned in Task 2.)
- **Floating window or non-Ava Review buffer focus inside a review tab:** Pressing `<C-w>=` while focused in a floating window or an unchanged/scratch buffer inside a review tab must still reset the sidebar/agent and equalize tiled editor windows cleanly. (Pinned in Tasks 1 and 2.)
- **Side-by-side split diff (`:AvaReview toggle split`) and multiple editor splits:** `base_win` (`ava_review_side = true`, `nowinfixwidth`) and the head window (or multiple `:vsplit` editors) must equalize evenly between restored sidebar and vertical agent panes. (Pinned in Task 1.)
- **Horizontal agent split alone vs paired, plus short terminals:** When a horizontal agent split is the sole window in the tab, `winfixheight` must be `false`; when paired with panel or editor, its height must clamp safely below `total_lines` on short terminals without squashing other windows or erroring. (Pinned in Task 1.)
- **Unchanged topology re-reset and `[read-only]` sessions:** `layout.reset(session)` must still restore dragged side widths when `session.layout_topology_key` has not changed, and `:AvaReview reset-layout` plus `<C-w>=` must remain available in `[read-only]` sessions. (Pinned in Tasks 1 and 2.)

---

### Task 1: Horizontal agent height helper and topology-aware `layout.reset(session)`

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/agent/window.lua`
- Modify: `lua/ava-review/views/layout.lua`
- Test: `tests/lua/layout_and_panel_toggle_spec.lua`

**Interfaces:**
- Consumes: `ava-review.views.layout.compute_layout_widths`, `ava-review.views.panel.render`, `ava-review.agent.window.get_vertical_width`
- Produces:
  - `require("ava-review.agent.window").get_horizontal_height(total_lines?: integer) -> integer`
  - `vim.w[win].ava_review_agent_horizontal = true` on horizontal agent split windows
  - `require("ava-review.views.layout").reset(session) -> boolean`

- [ ] **Step 1: Write failing tests in `tests/lua/layout_and_panel_toggle_spec.lua`**

Add tests covering:
1. `test_get_horizontal_height_scales_and_clamps_on_short_terminals`:
   - `agent_window.get_horizontal_height(50) == 15`
   - `agent_window.get_horizontal_height(80) == 24`
   - `agent_window.get_horizontal_height(18) == 12` (clamped safely below `total_lines - 6`, floor `5`)
2. `test_layout_reset_restores_side_widths_and_equalizes_middle_splits_across_topologies`:
   - **Sidebar + 2 Editor splits + Vertical Agent** (with `panel_width = 40`, `agent_width = 50`, `columns = 180`): manually drag `panel` to `70`, `ed1` to `15`, `agent` to `80` (same topology key as last reconcile!), call `layout.reset(review)` and assert `panel == 40`, `agent == 50`, `math.abs(ed1_width - ed2_width) <= 1`, and both `panel` and `agent` keep `winfixwidth == true`. Also assert panel header re-rendered to fit width `40` (not stale width `70` truncation).
   - **Split diff mode (`base_win` + head window)** between sidebar and agent: drag `panel` and `base_win`, call `layout.reset(review)` and assert `panel == 40`, `agent == 50`, and `math.abs(base_width - head_width) <= 1`.
   - **Floating window focus:** open a centered editor float in `review.tab`, drag `panel` to `65`, call `layout.reset(review)` while float is current window, assert float stays open and `panel == 40`.
   - **Sidebar + Vertical Agent (no Editor):** close editor splits, drag `panel` to `100`, call `layout.reset(review)` and assert `panel == 40` (`winfixwidth == true`) and `agent >= 135` (`winfixwidth == false`, taking the full editor width).
   - **Editor(s) + Vertical Agent (no Sidebar):** reopen editor, close sidebar, split editor into 2, drag `agent` to `90` and `ed1` to `20`, call `layout.reset(review)` and assert `agent == 50` (`winfixwidth == true`) and `math.abs(ed1_width - ed2_width) <= 1`.
   - **Sidebar + Editor(s) (no Agent):** reopen sidebar, close agent, drag `panel` to `80` and `ed1` to `20`, call `layout.reset(review)` and assert `panel == 40` (`winfixwidth == true`) and `math.abs(ed1_width - ed2_width) <= 1`.
   - **Editor(s) only (no Sidebar, no Agent):** close sidebar while 2 editor splits remain, drag `ed1` to `20`, call `layout.reset(review)` and assert `math.abs(ed1_width - ed2_width) <= 1`.
   - **Horizontal Agent split:** attach a horizontal agent (`open_for_direction(review, buf, "horizontal", ...)`), verify `vim.w[h_win].ava_review_agent_horizontal == true`, drag `h_win` height to `30` (in 50-line terminal) and `panel` width to `70`, call `layout.reset(review)` and assert `panel == 40`, `h_win` height == `15` (`winfixheight == true`), and editor splits equalize. Then close panel and editors so `h_win` is the sole window, call `layout.reset(review)` and assert `winfixheight == false`.
   - Verify `layout.reset(nil)` returns `false` and `review.layout_reconciling` is always `false` afterward.

- [ ] **Step 2: Run the focused test to confirm it fails**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/layout_and_panel_toggle_spec.lua`
Expected: FAIL because `get_horizontal_height` and `layout.reset` do not exist yet.

- [ ] **Step 3: Implement `get_horizontal_height` and `ava_review_agent_horizontal` in `lua/ava-review/agent/window.lua`**

- Add `function M.get_horizontal_height(total_lines)`: compute `lines = (type(total_lines) == "number" and total_lines > 0) and total_lines or vim.o.lines`, `max_height = math.max(5, lines - 6)`, `target_height = math.max(15, math.floor(lines * 0.3))`, return `math.min(target_height, max_height)`.
- In `style_agent_window(win, direction)`: for `direction == "horizontal"`, set `vim.w[win].ava_review_agent_horizontal = true` alongside `ava_review_side = true` and `winfixheight = true`.
- In `open_split_window`: replace inline horizontal height calculation with `M.get_horizontal_height()`.

- [ ] **Step 4: Implement `horizontal_agent_win` classification and `M.reset(session)` in `lua/ava-review/views/layout.lua`**

- Add `is_horizontal_agent_window(session, win)` checking `session.agent.buf` match and `vim.w[win].ava_review_agent_horizontal == true`.
- Update `M.classify_tab_windows(session)` to track `horizontal_agent_win` (without marking `has_editor = true`), including it in `topology_key`, and return `horizontal_agent_win` in the result table.
- Add small helpers (each `<= 45` lines):
  - `apply_horizontal_agent_height(info)` restoring `agent_window.get_horizontal_height(vim.o.lines)` + `winfixheight = true` when `info.panel_win ~= nil or info.has_editor or info.agent_win ~= nil`, or `winfixheight = false` when `horizontal_agent_win` is the sole tiled window.
  - `build_layout_plan(info)` shared by `M.reconcile` and `M.reset`.
  - `M.reset(session)`: guards (`session`, `closing`, `layout_reconciling`, valid `session.tab`), records `previous_panel_width`, runs `apply_layout_plan` + `apply_horizontal_agent_height` + (when current tab equals `session.tab`) `pcall(vim.cmd, "wincmd =")` inside a `pcall` that always clears `session.layout_reconciling = false`, updates `session.layout_topology_key`, re-renders panel via `require("ava-review.views.panel").render(session, session.view or {})` if `panel_win` is valid and its width changed, and returns `true`.

- [ ] **Step 5: Run focused tests and verify they pass**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/layout_and_panel_toggle_spec.lua`
Expected: `layout_and_panel_toggle_spec: ok`

- [ ] **Step 6: Commit Task 1**

```sh
git add lua/ava-review/agent/window.lua lua/ava-review/views/layout.lua tests/lua/layout_and_panel_toggle_spec.lua
git commit -m "feat(layout): add topology-aware layout.reset and horizontal agent height helper"
```

---

### Task 2: Wire `:AvaReview reset-layout`, `<Plug>(ava-review-reset-layout)`, global tab-aware `<C-w>=`, and Command Palette

help-me-pick: implement L1 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/session/commands.lua`
- Modify: `lua/ava-review/commands/schema/init.lua`
- Modify: `lua/ava-review/commands/dispatch.lua`
- Modify: `lua/ava-review/init.lua`
- Modify: `plugin/ava-review.lua`
- Modify: `lua/ava-review/keymaps.lua`
- Test: `tests/lua/command_spec/surface.lua`
- Test: `tests/lua/command_spec/dispatch.lua`
- Test: `tests/lua/palette_and_open_picker_spec/palette.lua`
- Test: `tests/lua/palette_and_open_picker_spec/filtering.lua`
- Test: `tests/lua/layout_and_panel_toggle_spec.lua`

**Interfaces:**
- Consumes: `require("ava-review.views.layout").reset(session)` from Task 1
- Produces:
  - `require("ava-review.session").reset_layout_current()`
  - `:AvaReview reset-layout` subcommand (palette entry `"Reset Layout"` `[reset-layout]`, `requires_session = true`)
  - `<Plug>(ava-review-reset-layout)` Normal-mode mapping -> `require("ava-review").action("reset_layout")`
  - `require("ava-review").defaults.keys.reset_layout = "<C-w>="` (managed by `ava-review.keymaps.bind_global_keys`)

- [ ] **Step 1: Write failing tests across command, palette, and layout specs**

1. In `tests/lua/command_spec/surface.lua`:
   - Update expected `ava-review.complete("", "Jpr ")` list to include `"reset-layout"` right after `"panel"`.
   - Update `"re"` and `"r"` prefix completion checks to assert `{ "reset-layout" }` (and explicitly assert `"review"` is still excluded).
   - Assert `ava-review.config.keys.reset_layout == "<C-w>="`, `<Plug>(ava-review-reset-layout)` exists in Normal mode (and not Visual mode), and default `<C-w>=` mapping has `desc == "Reset Ava Review layout or equalize windows"` and `expr == 1` and `noremap == 1`.
   - Test `ava-review.setup({ keys = { reset_layout = false } })` unbinds our `<C-w>=` while keeping `<Plug>(ava-review-reset-layout)`, does NOT delete an unrelated user `<C-w>=` mapping, `ava-review.setup({ keys = { reset_layout = "g=" } })` binds `"g="`, and `ava-review.setup({})` restores `<C-w>=` and cleans up `"g="`.
2. In `tests/lua/command_spec/dispatch.lua`:
   - Add `reset_layout_current` stub, assert `ava-review.command({ "reset-layout" })` and `ava-review.action("reset_layout")` invoke it, and assert `ava-review.command({ "reset-layout", "extra" })` emits `"does not accept arguments"` error.
3. In `tests/lua/palette_and_open_picker_spec/palette.lua`:
   - Update spec count assertion from `19` to `20` and verify `find_command_spec("reset-layout")` has `label == "Reset Layout"` and `requires_session == true`.
4. In `tests/lua/palette_and_open_picker_spec/filtering.lua`:
   - Update expected visible ID lists for linked PR (outside diff), minimal `[read-only]` session, and cached `[read-only]` session to include `"reset-layout"` right after `"panel"` (verifying it works in `[read-only]` sessions and stays hidden outside a session).
5. In `tests/lua/layout_and_panel_toggle_spec.lua`:
   - Add `test_ctrl_w_equals_resets_review_tab_from_any_window_and_passes_through_outside_session`:
     - In a review tab with sidebar + unchanged scratch buffer + vertical agent, focus the unchanged buffer (and also test from a float), drag sidebar to `75` and agent to `80`, press `<C-w>=` (`vim.api.nvim_feedkeys(..., "mx", false)`), and assert `panel == 40`, `agent == 50`, and editor fills middle.
     - Open a second non-review tab with 2 vertical splits sized `20` and `159`, press `<C-w>=`, and assert Neovim equalizes them (`math.abs(w1 - w2) <= 1`) cleanly with zero recursion or error.
     - Verify `:AvaReview reset-layout` runs the same smart reset inside the review tab (including when `review.is_read_only = true`).

- [ ] **Step 2: Run the focused test files to confirm they fail**

Run:
```sh
nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/layout_and_panel_toggle_spec.lua
```
Expected: FAIL on missing `reset-layout` subcommand, `<Plug>(ava-review-reset-layout)`, and `<C-w>=` mapping.

- [ ] **Step 3: Implement session command, schema entry, dispatch, defaults, `<Plug>`, and global tab-aware `<C-w>=`**

- `lua/ava-review/session/commands.lua`: inside `attach_view_commands`, add `session_mod.reset_layout_current` calling `run_with_current(session_mod, function(session) require("ava-review.views.layout").reset(session) end)`.
- `lua/ava-review/commands/schema/init.lua`: add `create_session_action_spec("reset-layout", "Reset Layout", "Reset sidebar and agent panel sizes for the visible layout and equalize editor splits.", "reset_layout_current")` directly after `"panel"`, and update `19` -> `20` in doc comments.
- `lua/ava-review/commands/dispatch.lua`: add `["reset-layout"] = "reset_layout_current"` in `ZERO_ARG_SESSION_METHODS` and `reset_layout = session.reset_layout_current` in `M.action`.
- `lua/ava-review/init.lua`: add `reset_layout = "<C-w>="` to `M.defaults.keys` and update its comment to note global keys (`palette`, `reset_layout`).
- `plugin/ava-review.lua`: define Normal-mode `<Plug>(ava-review-reset-layout)` dispatching `require("ava-review").action("reset_layout")`, and when `vim.fn.maparg("<C-w>=", "n") == ""` install the non-recursive `expr = true, remap = false` mapping with `desc = "Reset Ava Review layout or equalize windows"` returning `"<Cmd>lua require('ava-review').action('reset_layout')<CR>"` when `session.current() ~= nil` else `"<C-w>="`.
- `lua/ava-review/keymaps.lua`: add `RESET_LAYOUT_DESC = "Reset Ava Review layout or equalize windows"`, `bound_reset_layout_key = "<C-w>="`, and a `bind_reset_layout_key(config)` helper invoked by `M.bind_global_keys(config)` that deletes `bound_reset_layout_key` only when `existing.desc == RESET_LAYOUT_DESC` and binds `config.keys.reset_layout` (if non-empty string) using the same `expr = true, remap = false` callback returning `"<Cmd>lua require('ava-review').action('reset_layout')<CR>"` when active else `"<C-w>="`.

- [ ] **Step 4: Run focused tests and verify they pass**

Run:
```sh
nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/palette_and_open_picker_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/layout_and_panel_toggle_spec.lua
```
Expected: all three print `: ok`.

- [ ] **Step 5: Commit Task 2**

```sh
git add lua/ava-review/session/commands.lua lua/ava-review/commands/schema/init.lua lua/ava-review/commands/dispatch.lua lua/ava-review/init.lua plugin/ava-review.lua lua/ava-review/keymaps.lua tests/lua/command_spec/surface.lua tests/lua/command_spec/dispatch.lua tests/lua/palette_and_open_picker_spec/palette.lua tests/lua/palette_and_open_picker_spec/filtering.lua tests/lua/layout_and_panel_toggle_spec.lua
git commit -m "feat(keymaps): wire tab-aware <C-w>= and :AvaReview reset-layout"
```

---

### Task 3: Cheatsheet, README, and architecture docs + full verification

help-me-pick: implement L1 (hours=0.25 cause=known material=familiar stakes=none verified=yes)

**Files:**
- Modify: `lua/ava-review/views/cheatsheet.lua`
- Modify: `tests/lua/cheatsheet_spec.lua`
- Modify: `README.md`
- Modify: `docs/architecture.md`

**Interfaces:**
- Consumes: `ava-review.defaults.keys.reset_layout` from Task 2
- Produces: Updated cheatsheet modal entry and repository documentation.

- [ ] **Step 1: Write failing cheatsheet test in `tests/lua/cheatsheet_spec.lua`**

- Add `"<C-w>="` and `"Reset review layout (sidebar, agent, and editor splits)"` to `EXPECTED_DEFAULT_ITEMS`.
- In `test_custom_and_disabled_keys_render_dynamically`, verify custom `reset_layout` (or disabled `reset_layout = false`) renders dynamically (`(disabled)` with `AvaReviewMuted`).

- [ ] **Step 2: Run cheatsheet spec to confirm it fails**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua`
Expected: FAIL on missing `<C-w>=` entry.

- [ ] **Step 3: Update `lua/ava-review/views/cheatsheet.lua`, `README.md`, and `docs/architecture.md`**

- `lua/ava-review/views/cheatsheet.lua`: add `create_key_entry_from_binding(configured.reset_layout, "Reset review layout (sidebar, agent, and editor splits)")` in `create_session_and_agent_section_from_keys`.
- `README.md`:
  - Add `reset_layout = "<C-w>="` to the `opts.keys` snippet in Install.
  - Add `:AvaReview reset-layout` (default key: `<C-w>=`) row to the Use command table right after `:AvaReview panel`.
  - Document `<C-w>=` / `<Plug>(ava-review-reset-layout)` in the shortcuts section (noting Normal-mode tab-aware passthrough outside review tabs).
- `docs/architecture.md`:
  - Update `plugin/ava-review.lua`, `ava-review`, `ava-review.commands.schema` (19 -> 20 subcommands, mentioning `reset-layout`), and layout/agent window module descriptions in the Neovim plugin table.

- [ ] **Step 4: Run full workspace verification**

Run: `just check`
Expected: `fmt-check`, `lint`, Rust `test`, and `./scripts/test-lua.sh` all exit `0`.

- [ ] **Step 5: Commit Task 3**

```sh
git add lua/ava-review/views/cheatsheet.lua tests/lua/cheatsheet_spec.lua README.md docs/architecture.md
git commit -m "docs: document <C-w>= layout reset in cheatsheet, README, and architecture"
```

---

## Final Review

help-me-pick: bug-hunting-and-code-review L3 (hours=0.5 cause=known material=familiar stakes=none verified=yes)

Verify full branch against `main` via `/avandar-code-review`, full `/diff-review`, and archive the walkthrough under `docs/code-walkthroughs/2026-12-03_smart-layout-reset.md` before requesting human review.
