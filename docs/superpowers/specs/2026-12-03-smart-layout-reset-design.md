# Smart Review Layout Reset (`<C-w>=` and `:AvaReview reset-layout`) Design

**Date:** 2026-12-03
**Branch:** `feat/smart-layout-reset`
**Scope:** `ava-review.nvim` Lua frontend (`lua/ava-review/`, `plugin/ava-review.lua`, docs, and Lua specs)

## Intent and Why

In Neovim, `<C-w>=` (`:wincmd =`) equalizes window sizes across the current tab. During a `ava-review.nvim` review session, the tab has distinct structural roles: a left diff sidebar (`panel_width`), an optional middle editor area (which may hold one file, a side-by-side split diff, or multiple user splits), and an optional coding-agent terminal split (`agent_width` for vertical splits, or 30% height for horizontal splits).

Today, `lua/ava-review/views/layout.lua` sets `winfixwidth` on pinned side panes so opens and closes preserve sidebar widths, and only reconciles automatically when the window topology or terminal width changes. As a result, pressing `<C-w>=` after manually dragging or resizing the sidebar or agent panel leaves those panes stuck at their dragged widths (or equalizes them if `winfixwidth` was cleared) instead of restoring the layout to its configured proportions for the currently visible panels.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Make `<C-w>=` act as a topology-aware layout reset whenever an active `ava-review` review session exists in the current tab:
    - **Sidebar + Editor(s) + Vertical Agent:** restore sidebar to `panel_width` (`winfixwidth = true`), restore vertical agent to `agent_width` (`winfixwidth = true`), and equalize all middle editor splits (`:wincmd =`) across the remaining space.
    - **Sidebar + Vertical Agent (no Editor):** restore sidebar to `panel_width` (`winfixwidth = true`) and let the vertical agent expand (`winfixwidth = false`) to fill the entire remaining editor slot.
    - **Editor(s) + Vertical Agent (no Sidebar):** restore vertical agent to `agent_width` (`winfixwidth = true`) and equalize editor splits across the remaining space.
    - **Sidebar + Editor(s) (no Agent):** restore sidebar to `panel_width` (`winfixwidth = true`) and equalize editor splits across the remaining space.
    - **Editor(s) only or single window:** unfix side constraints and run standard `:wincmd =`.
  - When a horizontal agent split (`agent_direction = "horizontal"`) is open alongside other windows, restore its original split height (`max(15, floor(vim.o.lines * 0.3))`, `winfixheight = true`) before equalizing remaining splits (proposed default call).
  - Intercept `<C-w>=` globally in Normal mode with a tab-aware pass-through so it works from any window inside a review tab (panel, diffs, stream, conversation, agent Normal mode, unchanged files, `:vnew`, `:help`, quickfix, or floats) and falls straight through to native `<C-w>=` in tabs without a `ava-review` session.
  - Expose `:AvaReview reset-layout` in the declarative Command Palette schema, `<Plug>(ava-review-reset-layout)`, and configurable `config.keys.reset_layout = "<C-w>="` (set to `false` to disable or remap).
  - Re-render the sidebar panel header if resetting changed the sidebar window's width so truncated titles and branch details re-fit cleanly.
- **Non-Goals:**
  - Changing any Rust engine crates (`crates/review-*`, `crates/ava-review`) or JSON-RPC protocol.
  - Binding `<C-w>=` in Terminal mode (`t`), which would interfere with terminal shortcuts inside Claude/Codex.
  - Fighting manual window resizes while the user has not triggered a reset or topology change.
- **Anti-Goals:**
  - Breaking or recursively re-triggering `<C-w>=` in non-review tabs.
  - Forcing equal widths onto the diff sidebar or vertical agent panel when an editor is visible.
  - Disabling layout reset in `[read-only]` sessions (window resizing needs no engine RPC).

## Constraints

- Pure layout calculation in `lua/ava-review/views/layout.lua` (`compute_layout_widths`) stays free of Neovim window mutations; horizontal height computation lives in a pure helper (`get_horizontal_height` in `lua/ava-review/agent/window.lua`) matching `get_vertical_width`.
- Per `AGENTS.md`, `:AvaReview reset-layout` must be registered in `lua/ava-review/commands/schema/init.lua` with a human-readable label (`"Reset Layout"`), concise 1-sentence help text, and `requires_session = true` (no `is_live_session` restriction so it works in `[read-only]` sessions).
- All user-facing docs (`README.md`, `docs/architecture.md`, `lua/ava-review/views/cheatsheet.lua`) stay synchronized in the same change.
- No em dashes in code comments, help text, or docs.

## Approaches Considered

### 1. `<C-w>=` Keymap Scope (Decision A1)

- **Global tab-aware Normal-mode mapping (`config.keys.reset_layout = "<C-w>="`) (Chosen):** Uses a non-recursive `expr = true, remap = false` mapping in `plugin/ava-review.lua` and `lua/ava-review/keymaps.lua`. In a tab with an active `ava-review` session it dispatches `require("ava-review").action("reset_layout")` via `<Cmd>lua ...<CR>`; outside a review tab it returns the literal key (`<C-w>=`) with `remap = false` so Neovim executes native `:wincmd =` with zero recursion. Works from every window in a review tab (including unchanged files, `:help`, quickfix, and floats), and cleans up cleanly when `setup({ keys = { reset_layout = false | "<other>" } })` runs.
- *Rejected:* Buffer-local binding on `ava-review`-owned buffers only. Leaves `<C-w>=` broken whenever the reviewer focuses an unchanged file, `:vnew`, `:help`, or quickfix split inside the review tab.

### 2. Command Surface (Decision A2)

- **`:AvaReview reset-layout` in the Command Palette + `<Plug>(ava-review-reset-layout)` + `keys.reset_layout` (Chosen):** Gives full parity with `:AvaReview panel`, `:AvaReview agent`, and `:AvaReview toggle`, keeps the action discoverable from bare `:AvaReview` and `:AvaReview keys`, and satisfies the schema-to-TUI invariant.
- *Rejected:* Keymap and `<Plug>` only. Hides the action from the Command Palette and command-line completion.

### 3. Layout Reset Implementation

- **Force-reconcile side panels + `:wincmd =` in `layout.reset(session)` (Chosen):** Reuses `classify_tab_windows`, `compute_layout_widths`, and `apply_layout_plan`, adds horizontal agent height reset, guards the whole operation with `session.layout_reconciling = true` (restored via `pcall` cleanup), runs `:wincmd =` in `session.tab` so all middle editor splits equalize while respecting pinned `winfixwidth` / `winfixheight`, and re-renders the panel if its width changed.
- *Rejected:* Manually computing pixel/column widths for arbitrary nested vertical and horizontal editor split trees in Lua. Re-implements Neovim's `win_equal()` poorly and misses nested horizontal splits.

## Design Summary

- **Agent horizontal sizing (`lua/ava-review/agent/window.lua`):**
  - Export pure `M.get_horizontal_height(total_lines)` computing `math.max(15, math.floor(lines * 0.3))` clamped safely against `total_lines` (defaulting to `vim.o.lines`), used by both `open_split_window` and `layout.reset`.
  - Tag horizontal agent split windows with `vim.w[win].ava_review_agent_horizontal = true` in `style_agent_window` (parallel to `vim.w[win].ava_review_agent_vertical = true`).
- **Layout manager (`lua/ava-review/views/layout.lua`):**
  - Extend `classify_tab_windows(session)` to also identify `horizontal_agent_win` (`vim.w[win].ava_review_agent_horizontal == true` displaying `session.agent.buf`) without counting it as an editor window (`has_editor`).
  - Export `M.reset(session)`:
    1. Return `false` if `session` is missing, closing, currently reconciling, or `session.tab` is invalid.
    2. Classify windows and record `previous_panel_width` (if `panel_win` exists).
    3. Under `session.layout_reconciling = true` (with guaranteed reset to `false` on error):
       - Compute and apply the vertical layout plan (`panel_width`, `agent_width`, `panel_fixwidth`, `agent_fixwidth`) via `compute_layout_widths` and `apply_layout_plan`, updating `session.layout_topology_key`.
       - If `horizontal_agent_win` is present: when other non-floating windows exist, restore its height via `agent_window.get_horizontal_height(vim.o.lines)` and set `winfixheight = true`; when it is the sole window, set `winfixheight = false`.
       - If `vim.api.nvim_get_current_tabpage() == session.tab`, run `pcall(vim.cmd, "wincmd =")` to equalize middle editor splits (widths and heights) while pinned side panels keep their restored dimensions.
    4. If `panel_win` is valid and its width changed from `previous_panel_width`, call `require("ava-review.views.panel").render(session, session.view or {})`.
    5. Return `true`.
- **Command, session, keymaps, and cheatsheet:**
  - `lua/ava-review/session/commands.lua`: add `session_mod.reset_layout_current()` invoking `layout.reset(session)` via `run_with_current`.
  - `lua/ava-review/commands/schema/init.lua`: add `"reset-layout"` (`label = "Reset Layout"`, `help = "Reset sidebar and agent panel sizes for the visible layout and equalize editor splits."`, `requires_session = true`, dispatching `reset_layout_current`). Total subcommands becomes 20.
  - `lua/ava-review/commands/dispatch.lua`: add `["reset-layout"] = "reset_layout_current"` to `ZERO_ARG_SESSION_METHODS` and `reset_layout = session.reset_layout_current` to `M.action`.
  - `lua/ava-review/init.lua`: add `reset_layout = "<C-w>="` to `M.defaults.keys`.
  - `plugin/ava-review.lua`: define `<Plug>(ava-review-reset-layout)` and install the default tab-aware `<C-w>=` Normal-mode mapping when `<C-w>=` is currently unmapped.
  - `lua/ava-review/keymaps.lua`: manage `keys.reset_layout` in `bind_global_keys(config)` using the plugin-owned mapping check (`existing.desc == RESET_LAYOUT_DESC`), supporting custom remap or `false` disable cleanly without touching unrelated user mappings.
  - `lua/ava-review/views/cheatsheet.lua`: list `keys.reset_layout` under "Review Session & Agent".
  - Update `README.md` and `docs/architecture.md` with `:AvaReview reset-layout`, `<Plug>(ava-review-reset-layout)`, and `keys.reset_layout = "<C-w>="`.
- **Left to the builder:** Exact helper decomposition (keeping functions <= 45 lines per `AGENTS.md`), test structure across existing Lua spec files, and preserving existing test assertions that enumerate subcommand count/prefix completion (including `"r"` / `"re"` completion now matching `"reset-layout"` while still excluding alias `"review"`).
