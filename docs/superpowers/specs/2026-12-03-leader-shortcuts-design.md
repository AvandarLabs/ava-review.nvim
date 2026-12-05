# Default Leader Shortcuts Migration (`<leader>a` and `<leader>A`) Design

## Intent and Why

`ava-review.nvim` recently codified its binding four-tier Neovim shortcut convention (`JPR-6`) in `AGENTS.md` and `docs/decisions.md`. Tier 2 reserves `<leader>` defaults strictly for opening the two highest-frequency top-level panels/modals: the Command Palette and the Coding Agent Panel. Before `JPR-4`, those two defaults were split inconsistently across tiers (`palette = "<leader>J"` and `toggle_agent = "ga"`), making the Command Palette require Shift+J and keeping the Agent Panel under a `g`-prefix alongside editing actions.

`JPR-4` completes the Tier 2 migration so:

- Command Palette opens globally with `<leader>a` (lowercase `a`, replacing `<leader>J`).
- Agent Panel toggles inside review sessions and the agent terminal with `<leader>A` (uppercase `A`, replacing `ga`).
- Both remain configurable via `setup({ keys = ... })`, disableable with `false`, and routed through `<Plug>(ava-review-palette)` and `<Plug>(ava-review-toggle-agent)`.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Change the default `keys.palette` to `<leader>a` in `plugin/ava-review.lua`, `lua/ava-review/init.lua`, and `lua/ava-review/keymaps.lua` (including `bound_palette_key` cleanup tracking).
  - Change the default `keys.toggle_agent` to `<leader>A` in `lua/ava-review/init.lua` so every session review buffer (`bind_session_keys`), agent terminal Normal-mode hide mapping (`lua/ava-review/agent/terminal.lua`), float footer (`lua/ava-review/agent/window.lua`), and keyboard shortcuts cheatsheet (`lua/ava-review/views/cheatsheet.lua`) pick up `<leader>A`.
  - Replace the hardcoded `"press ga to open"` background-float toast in `lua/ava-review/agent/init.lua` with a pure helper that formats the active `config.keys.toggle_agent` binding (falling back to `:AvaReview agent` when disabled).
  - Ensure `<leader>J` and `ga` leave no stale default mappings anywhere.
  - Update test helpers (so buffer-local keymap checks resolve `<leader>` via Neovim's `maparg`), update all Lua specs, and update `AGENTS.md`, `README.md`, `docs/architecture.md`, and `docs/decisions.md`.
- **Non-Goals:**
  - Binding `toggle_agent` (`<leader>A`) globally in `plugin/ava-review.lua` outside review sessions: `<Plug>(ava-review-toggle-agent)` requires an active review session in the current tab, so a global default would hijack `<leader>A` in unrelated editing buffers only to report `"no review open in this tab"`.
  - Binding `toggle_agent` in Terminal mode (`"t"`) inside the agent terminal: `<leader>` is commonly `<Space>` or `\`, so binding `<leader>A` in Terminal mode would intercept or delay normal typing to the coding agent. Normal-mode (`"n"`) `<leader>A` (alongside `:q`, `<C-q>`, `<M-q>`, and toggleterm's `open_mapping`) remains the clean hide control.
  - Adding `toggle_agent` to non-changed worktree buffers via `bind_tab_aware_*`: keeping `toggle_agent` in `bind_session_keys` and `bind_agent_buffer_keys` avoids returning raw `<leader>A` from an `expr` fallback outside review tabs.
  - Changing any Rust code, JSON-RPC protocol version, `<Plug>(ava-review-*)` names, or user `setup({ keys = ... })` override behavior.
- **Anti-Goals:**
  - Keeping legacy `<leader>J` or `ga` fallback bindings alongside `<leader>a` and `<leader>A`: the acceptance criteria require clean replacement with zero stale defaults.

## Approaches Considered

1. **Direct default swap across `plugin/ava-review.lua`, `lua/ava-review/init.lua`, and `lua/ava-review/keymaps.lua`, keeping `toggle_agent` session-scoped and making the background-float toast dynamic (Chosen):**
   - Cleanly updates all three default-definition sites (`plugin/ava-review.lua`, `lua/ava-review/init.lua`, `lua/ava-review/keymaps.lua`) so startup binding, `setup()` rebinding/disabling, and session/agent-terminal bindings stay completely synchronized.
   - Fixes the latent hardcoded `ga` string in `lua/ava-review/agent/init.lua` (`maybe_notify_background_float`) by reading `config.keys.toggle_agent` through a pure `build_background_float_notice_from_config(config, dispatch)` helper.
   - Preserves existing scope boundaries (`palette` global, `toggle_agent` session-scoped + agent terminal Normal mode) and avoids shadowing `<leader>A` outside reviews.
2. **Make `toggle_agent` global in `plugin/ava-review.lua` like `palette`:**
   - Rejected because `:AvaReview agent` / `<Plug>(ava-review-toggle-agent)` has no behavior outside an active review tab, so claiming `<leader>A` globally would break users' personal `<leader>A` mappings in ordinary coding buffers.
3. **Only swap the strings in `plugin/ava-review.lua` and `lua/ava-review/init.lua`, leaving `maybe_notify_background_float` hardcoded as `"press <leader>A to open"`:**
   - Rejected because `lua/ava-review/agent/window.lua` and `lua/ava-review/views/cheatsheet.lua` already derive their toggle-agent hints from `config.keys.toggle_agent`; hardcoding `<leader>A` in `lua/ava-review/agent/init.lua` would show a wrong shortcut whenever a user remaps or disables `keys.toggle_agent`.

## Component Design

### 1. Global Palette Default (`<leader>a`)

- `plugin/ava-review.lua`: check `vim.fn.maparg("<leader>a", "n") == ""` and map `"<leader>a"` -> `"<Plug>(ava-review-palette)"` (`remap = true, silent = true, desc = "Open Ava Review command palette"`). Existing user maps on `<leader>a` are never overwritten at plugin load time.
- `lua/ava-review/init.lua`: set `M.defaults.keys.palette = "<leader>a"` and update the `M.bind_global_keys` docstring.
- `lua/ava-review/keymaps.lua`: initialize `bound_palette_key = "<leader>a"` and update the `M.bind_global_keys` docstring so `setup({ keys = { palette = false } })` or a custom `keys.palette` removes the initial `<leader>a` mapping (only when its `rhs == "<Plug>(ava-review-palette)"`) and restores `<leader>a` on default `setup({})`.

### 2. Session & Agent Terminal Default (`<leader>A`)

- `lua/ava-review/init.lua`: set `M.defaults.keys.toggle_agent = "<leader>A"`.
- `lua/ava-review/keymaps.lua`: `bind_session_keys` already maps `keys.toggle_agent` in Normal mode (`nowait = true, remap = true, silent = true`) to `<Plug>(ava-review-toggle-agent)` across diff buffers, base splits, stream, PR sidebar panel, PR conversation, and files opened in the review main window. Because `<leader>a` and `<leader>A` differ by case on the second character, `nowait = true` on `<leader>A` does not conflict with global `<leader>a`.
- `lua/ava-review/agent/terminal.lua`: `bind_agent_buffer_keys` already maps `config.keys.toggle_agent` in Normal mode (`"n"`) on the agent terminal buffer to `on_toggle_hide`.
- `lua/ava-review/agent/window.lua`: `build_float_footer_from_config` already formats `config.keys.toggle_agent` into the float footer (`" :q / <leader>A hide without quitting "`).
- `lua/ava-review/views/cheatsheet.lua`: already reads `config.keys.palette` and `config.keys.toggle_agent` dynamically.

### 3. Dynamic Background-Float Toast (`lua/ava-review/agent/init.lua`)

- Add pure helper `M.build_background_float_notice_from_config(config, dispatch)`:
  - When `config.keys.toggle_agent` is a non-empty string, uses `("press %s to open"):format(toggle_key)`.
  - Otherwise (when `false`, `nil`, or `""`), falls back to `"run :AvaReview agent to open"`.
  - Formats `"sent %d thread(s) to agent (%s)"` when `dispatch.threadIds` is non-empty, else `"sent prompt to agent (%s)"`.
- Update `maybe_notify_background_float(dispatch)` to call `M.build_background_float_notice_from_config(config, dispatch)`.

### 4. Test Harness & Coverage

- `tests/lua/support/helpers.lua`: add `M.find_buf_map(buf, mode, lhs)` using `vim.api.nvim_buf_call(buf, function() return vim.fn.maparg(lhs, mode, false, true) end)` gated on `mapping.buffer == 1` so leader-prefixed buffer maps (`<leader>A`) resolve accurately under any `mapleader` (default `\` or custom `<Space>`) without matching global maps; delegate `M.has_buf_map` to `M.find_buf_map`.
- `tests/lua/command_spec/surface.lua`: assert `palette == "<leader>a"`, `toggle_agent == "<leader>A"`, `<leader>a` bound at plugin load, `<leader>J` unbound, disable/custom/restore lifecycle for `<leader>a`, and `<leader>A` bound (with `ga` unbound) by `bind_buffer_keys`.
- `tests/lua/session_shortcuts_spec.lua`: use `helpers.find_buf_map`, verify `<leader>A` -> `<Plug>(ava-review-toggle-agent)` and `ga == false` across panel, stream, diff, base split, and conversation buffers, dispatch `<leader>A` via `helpers.press_key("<leader>A")`, and verify `toggle_agent = false` leaves both `<leader>A` and `ga` unbound while keeping `<Plug>(ava-review-toggle-agent)`.
- `tests/lua/agent_terminal_spec.lua`: verify Normal-mode `<leader>A` (and absence of `ga`) on the agent terminal buffer, press `<leader>A` to hide, and verify default float footer displays `<leader>A` (in addition to custom `gA`).
- `tests/lua/agent_spec/lifecycle.lua`: replace `ga` hide test in dedicated agent tab with `<leader>A` and verify `agent.build_background_float_notice` for default `<leader>A`, custom key, and disabled (`false`) configurations.
- `tests/lua/cheatsheet_spec.lua`: assert default cheatsheet includes `<leader>a` and `<leader>A` and excludes `<leader>J` and `ga`.
- `tests/lua/shortcut_conventions_spec.lua`: already guards `ava-review.defaults.keys` and `plugin/ava-review.lua` with `APPROVED_LEADER_KEYS = { palette = true, toggle_agent = true }`; runs unchanged and enforces that the new `<leader>a`/`<leader>A` defaults conform to Tier 2 and `<Plug>` parity.

### 5. Documentation Alignment

- `AGENTS.md`: update Tier 2 description to state `(palette = "<leader>a" and toggle_agent = "<leader>A")` (removing the pre-migration `JPR-4` note).
- `README.md`: update the `lazy.nvim` `keys` snippet (`<leader>a`), `opts.keys` comments (`palette = "<leader>a"`, `toggle_agent = "<leader>A"`), `:AvaReview` and `:AvaReview agent` rows in the command table, and the review-wide shortcuts table (`<leader>A`).
- `docs/architecture.md`: update `plugin/ava-review.lua`, `ava-review`, `ava-review.agent`, and `ava-review.views.cheatsheet` rows to reflect `<leader>a` and `<leader>A`.
- `docs/decisions.md`: update stale `<leader>J` and `ga` references in the Command Palette filtering ADR, the coding-agent orchestration ADR, and the four-tier shortcut convention ADR so all active architectural docs match reality.
