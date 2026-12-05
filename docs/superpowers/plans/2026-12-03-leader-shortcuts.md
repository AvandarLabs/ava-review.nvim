# Default Leader Shortcuts Migration (`<leader>a` and `<leader>A`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate the plugin's default leader-key shortcuts so Command Palette opens with `<leader>a` (replacing `<leader>J`) and Agent Panel toggles with `<leader>A` (replacing `ga`), make background-float agent toasts reflect `config.keys.toggle_agent`, and update all tests and docs.

**Architecture:** `plugin/ava-review.lua`, `lua/ava-review/init.lua`, and `lua/ava-review/keymaps.lua` stay synchronized on `<leader>a` for global `<Plug>(ava-review-palette)` and `<leader>A` for session-scoped `<Plug>(ava-review-toggle-agent)` (keeping `toggle_agent` session-scoped plus Normal-mode inside the agent terminal). `lua/ava-review/agent/init.lua` formats its background-float completion toast through pure `build_background_float_notice_from_config(config, dispatch)` so it reflects default, custom, or disabled `keys.toggle_agent`. Lua test helpers resolve buffer-local maps via Neovim's `maparg()` so `<leader>` sequences verify under any `mapleader`.

**Tech Stack:** Lua (Neovim 0.11+ headless specs via `nvim --headless -u NONE -i NONE -l` and `./scripts/test-lua.sh`), Markdown documentation, `just check`.

---

## File Structure

- **Modify:** `plugin/ava-review.lua` - change initial global default mapping from `<leader>J` to `<leader>a` (keeping `<Plug>(ava-review-palette)` and `<Plug>(ava-review-toggle-agent)` intact).
- **Modify:** `lua/ava-review/init.lua` - change `M.defaults.keys.palette` to `"<leader>a"`, `M.defaults.keys.toggle_agent` to `"<leader>A"`, and update `M.bind_global_keys` docstring.
- **Modify:** `lua/ava-review/keymaps.lua` - change `bound_palette_key` initial value from `"<leader>J"` to `"<leader>a"` and update `M.bind_global_keys` docstring.
- **Modify:** `lua/ava-review/agent/init.lua` - add exported pure helper `M.build_background_float_notice_from_config(config, dispatch)` and call it from `maybe_notify_background_float`.
- **Modify:** `tests/lua/support/helpers.lua` - add `M.find_buf_map(buf, mode, lhs)` using `nvim_buf_call` + `vim.fn.maparg(..., false, true)` gated on `mapping.buffer == 1`, and delegate `M.has_buf_map` to it.
- **Modify:** `tests/lua/command_spec/surface.lua` - assert `<leader>a` and `<leader>A` defaults, absence of stale `<leader>J` / `ga`, and disable/remap/restore lifecycle.
- **Modify:** `tests/lua/session_shortcuts_spec.lua` - assert `<leader>A` -> `<Plug>(ava-review-toggle-agent)` and absence of `ga` across panel, stream, diff, base split, and conversation buffers, plus `<leader>A` dispatch and disabled override.
- **Modify:** `tests/lua/agent_terminal_spec.lua` - assert Normal-mode `<leader>A` hide map (and absence of `ga`) on agent terminal buffer and `<leader>A` in default float footer.
- **Modify:** `tests/lua/agent_spec.lua` and `tests/lua/agent_spec/lifecycle.lua` - use `<leader>A` in dedicated agent tab hide test, capture `ava-review.info` notices in test context, and test `build_background_float_notice_from_config` plus live float background notification.
- **Modify:** `tests/lua/cheatsheet_spec.lua` - assert `<leader>a` and `<leader>A` appear in default cheatsheet and stale `<leader>J` / `ga` do not.
- **Modify:** `AGENTS.md`, `README.md`, `docs/architecture.md`, `docs/decisions.md` - update all active documentation references from `<leader>J` and `ga` to `<leader>a` and `<leader>A`.

---

### Task 1: Migrate default `palette` (`<leader>a`) and `toggle_agent` (`<leader>A`) shortcuts

**Files:**
- Modify: `tests/lua/support/helpers.lua:42-50`
- Modify: `tests/lua/command_spec/surface.lua:74-171`
- Modify: `tests/lua/session_shortcuts_spec.lua:1-130`
- Modify: `tests/lua/agent_terminal_spec.lua:85-95`, `232-246`
- Modify: `tests/lua/agent_spec/lifecycle.lua:144-163`
- Modify: `tests/lua/cheatsheet_spec.lua:103-141`
- Modify: `plugin/ava-review.lua:18-24`
- Modify: `lua/ava-review/init.lua:48-86`
- Modify: `lua/ava-review/keymaps.lua:1-34`

- [ ] **Step 1: Update Lua test helper and write failing assertions for `<leader>a` and `<leader>A`**

In `tests/lua/support/helpers.lua`, replace `M.has_buf_map` with `M.find_buf_map` (resolving `<leader>` via Neovim's `maparg()`) and delegate `M.has_buf_map`:

```lua
--- Returns the buffer-local keymap dictionary for `lhs` in `mode` on `buf`,
--- translating `<leader>` and keycodes via Neovim's `maparg()`, or `nil`.
function M.find_buf_map(buf, mode, lhs)
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return nil
    end
    local mapping = vim.api.nvim_buf_call(buf, function()
        return vim.fn.maparg(lhs, mode, false, true)
    end)
    if type(mapping) == "table" and mapping.buffer == 1 and mapping.lhs ~= nil then
        return mapping
    end
    return nil
end

--- Whether buffer `buf` defines a buffer-local mapping for `lhs` in `mode`.
function M.has_buf_map(buf, mode, lhs)
    return M.find_buf_map(buf, mode, lhs) ~= nil
end
```

In `tests/lua/command_spec/surface.lua`:
- Require `helpers = dofile(root .. "/tests/lua/support/helpers.lua")`.
- Update line 78 to assert `ava-review.config.keys.palette == "<leader>a"` and `ava-review.config.keys.toggle_agent == "<leader>A"`.
- Update lines 120-141 to assert:
  - `vim.fn.maparg("<leader>a", "n", false, true).rhs == "<Plug>(ava-review-palette)"`
  - `vim.fn.maparg("<leader>J", "n", false, true).lhs == nil`
  - Disabling `palette = false` removes `<leader>a` while keeping `<Plug>(ava-review-palette)`
  - Custom `palette = "<leader>gj"` binds `<leader>gj` and leaves `<leader>a` unbound
  - Default `ava-review.setup({})` restores `<leader>a` and cleans up `<leader>gj`
- In the `bind_buffer_keys` assertions (lines 157-169), also assert `helpers.has_buf_map(key_buf, "n", "<leader>A")` and `not helpers.has_buf_map(key_buf, "n", "ga")`.

In `tests/lua/session_shortcuts_spec.lua`:
- Update header comment to reference `gS`, `gs`, and `<leader>A`.
- Delegate `find_buf_normal_map(buf, lhs)` to `helpers.find_buf_map(buf, "n", lhs)`.
- In `default_maps`: replace `ga = "<Plug>(ava-review-toggle-agent)"` with `["<leader>A"] = "<Plug>(ava-review-toggle-agent)"` and add `ga = false`.
- Replace `helpers.press_key("ga")` with `helpers.press_key("<leader>A")`.
- In `custom_maps`: keep `ga = false` and add `["<leader>A"] = false`.

In `tests/lua/agent_terminal_spec.lua`:
- Lines 88-93: assert `helpers.has_buf_map(state.buf, "n", "<leader>A")`, assert `not helpers.has_buf_map(state.buf, "n", "ga")`, and call `helpers.press_key("<leader>A")` checking `toggled == 2`.
- In section 4 (float footer): also assert default `ava-review.setup({ agent_load_toggleterm = false, agent_direction = "float" })` renders `"<leader>A"` (and not `"ga"`) in the float footer before testing the custom `"gA"` override.

In `tests/lua/agent_spec/lifecycle.lua`:
- Lines 144, 159-161: replace `helpers.press_key("ga")` with `helpers.press_key("<leader>A")` and update comment/assertion messages.

In `tests/lua/cheatsheet_spec.lua`:
- Replace `"ga"` with `"<leader>A"` and `"<leader>J"` with `"<leader>a"` in `EXPECTED_DEFAULT_ITEMS`.
- Assert `text:find("<leader>J", 1, true) == nil` and `text:find("\n  ga ", 1, true) == nil` in `test_default_layout_contains_all_sections_and_real_keybindings`.

- [ ] **Step 2: Run updated specs to verify RED failure**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/session_shortcuts_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_terminal_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua
```
Expected: All four FAIL asserting `<leader>a` / `<leader>A` while defaults are still `<leader>J` / `ga`.

- [ ] **Step 3: Update production defaults in `plugin/ava-review.lua`, `lua/ava-review/init.lua`, and `lua/ava-review/keymaps.lua`**

In `plugin/ava-review.lua`:
```lua
if vim.fn.maparg("<leader>a", "n") == "" then
    vim.keymap.set("n", "<leader>a", "<Plug>(ava-review-palette)", { remap = true, silent = true, desc = "Open Ava Review command palette" })
end
```

In `lua/ava-review/init.lua`:
```lua
    keys = {
        palette = "<leader>a",
        comment = "gc",
        suggest_comment = "gC",
        file_comment = "gf",
        pr_comment = "gp",
        full_diff = "gF",
        toggle_viewed = "gv",
        thread_popup = "gt",
        next_thread = "]t",
        prev_thread = "[t",
        send_agent = "gS",
        submit_review = "gs",
        toggle_agent = "<leader>A",
        toggle_panel = "gP",
    },
```
And update `M.bind_global_keys` docstring to `(default <leader>a)`.

In `lua/ava-review/keymaps.lua`:
```lua
local bound_palette_key = "<leader>a"
```
And update `M.bind_global_keys` docstring to `(default <leader>a)`.

- [ ] **Step 4: Run updated specs and convention guard to verify GREEN**

Run:
```bash
nvim --headless -u NONE -i NONE -l tests/lua/command_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/session_shortcuts_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_terminal_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/cheatsheet_spec.lua
nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
```
Expected: Every spec prints `...: ok` and exits 0.

- [ ] **Step 5: Commit Task 1**

```bash
git add plugin/ava-review.lua lua/ava-review/init.lua lua/ava-review/keymaps.lua \
  tests/lua/support/helpers.lua tests/lua/command_spec/surface.lua \
  tests/lua/session_shortcuts_spec.lua tests/lua/agent_terminal_spec.lua \
  tests/lua/agent_spec/lifecycle.lua tests/lua/cheatsheet_spec.lua
git commit -m "feat(keys): change default palette to <leader>a and agent toggle to <leader>A"
```

---

### Task 2: Make background-float agent notification reflect `config.keys.toggle_agent`

**Files:**
- Modify: `tests/lua/agent_spec.lua:60-79`
- Modify: `tests/lua/agent_spec/lifecycle.lua:160-205`
- Modify: `lua/ava-review/agent/init.lua:196-205`

- [ ] **Step 1: Write failing tests for dynamic background-float toast notice**

In `tests/lua/agent_spec.lua`, record `ava-review.info` calls in `context.infos`:
```lua
    local errors = {}
    local infos = {}
    jpr.error = function(message)
        errors[#errors + 1] = message
    end
    jpr.info = function(message)
        infos[#infos + 1] = message
    end
```
And include `infos = infos` in the returned `context` table.

In `tests/lua/agent_spec/lifecycle.lua`, add `test_background_float_notice_reflects_configured_toggle_agent_key(context)`:
```lua
local function test_background_float_notice_reflects_configured_toggle_agent_key(context)
    local review = context.review
    assert(
        agent.build_background_float_notice_from_config(jpr.defaults, { threadIds = { "loc-1", "loc-2" } })
            == "sent 2 thread(s) to agent (press <leader>A to open)",
        "default float notice uses <leader>A for threads"
    )
    assert(
        agent.build_background_float_notice_from_config(jpr.defaults, {})
            == "sent prompt to agent (press <leader>A to open)",
        "default float notice uses <leader>A for prompt"
    )
    assert(
        agent.build_background_float_notice_from_config({ keys = { toggle_agent = "gA" } }, { threadIds = { "loc-1" } })
            == "sent 1 thread(s) to agent (press gA to open)",
        "custom float notice reflects keys.toggle_agent"
    )
    assert(
        agent.build_background_float_notice_from_config({ keys = { toggle_agent = false } }, { threadIds = { "loc-1" } })
            == "sent 1 thread(s) to agent (run :AvaReview agent to open)",
        "disabled toggle_agent falls back to :AvaReview agent"
    )

    local saved_direction = jpr.config.agent_direction
    jpr.config.agent_direction = "float"
    local infos_before = #context.infos
    agent.deliver_dispatch(review, {
        round = 8,
        kind = "send",
        threadIds = { "loc-1" },
        prompt = "Float toast prompt",
        profile = { kind = "claude", submitKey = "enter", submitDelayMs = 20 },
    })
    assert(vim.wait(3000, function()
        return #context.infos > infos_before
    end), "background float delivery emits info notice")
    assert(
        context.infos[#context.infos] == "sent 1 thread(s) to agent (press <leader>A to open)",
        "live float notice uses <leader>A: " .. tostring(context.infos[#context.infos])
    )
    agent.close(review)
    jpr.config.agent_direction = saved_direction
end
```
Invoke `test_background_float_notice_reflects_configured_toggle_agent_key(context)` before `test_agent_toggle_preserves_last_window_and_session_close_stops_job(context)`.

- [ ] **Step 2: Run `agent_spec.lua` to verify RED failure**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua`
Expected: FAIL because `agent.build_background_float_notice_from_config` is `nil`.

- [ ] **Step 3: Implement `M.build_background_float_notice_from_config` in `lua/ava-review/agent/init.lua`**

Replace `maybe_notify_background_float` in `lua/ava-review/agent/init.lua`:

```lua
--- Builds the background-float completion toast using `config.keys.toggle_agent`,
--- falling back to `:AvaReview agent` when the shortcut is disabled.
function M.build_background_float_notice_from_config(config, dispatch)
    local keys = type(config) == "table" and type(config.keys) == "table" and config.keys or {}
    local toggle_key = keys.toggle_agent
    local open_hint = (type(toggle_key) == "string" and toggle_key ~= "")
        and ("press %s to open"):format(toggle_key)
        or "run :AvaReview agent to open"
    local thread_count = type(dispatch) == "table" and type(dispatch.threadIds) == "table" and #dispatch.threadIds or 0
    if thread_count > 0 then
        return ("sent %d thread(s) to agent (%s)"):format(thread_count, open_hint)
    end
    return ("sent prompt to agent (%s)"):format(open_hint)
end

local function maybe_notify_background_float(dispatch)
    local config = jpr().config
    if (config.agent_direction or "vertical") ~= "float" then
        return
    end
    jpr().info(M.build_background_float_notice_from_config(config, dispatch))
end
```

- [ ] **Step 4: Run `agent_spec.lua` to verify GREEN**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua`
Expected: PASS (`agent_spec: ok`).

- [ ] **Step 5: Commit Task 2**

```bash
git add lua/ava-review/agent/init.lua tests/lua/agent_spec.lua tests/lua/agent_spec/lifecycle.lua
git commit -m "feat(agent): format background float toast from keys.toggle_agent"
```

---

### Task 3: Update active documentation and run full workspace verification

**Files:**
- Modify: `AGENTS.md:83-89`
- Modify: `README.md:30-69`, `85-106`, `180-191`
- Modify: `docs/architecture.md:325-370`
- Modify: `docs/decisions.md:1047-1127`, `1355-1401`

- [ ] **Step 1: Update `AGENTS.md`, `README.md`, `docs/architecture.md`, and `docs/decisions.md`**

- `AGENTS.md`: update Tier 2 parenthetical to `(currently palette = "<leader>a" and toggle_agent = "<leader>A")`.
- `README.md`:
  - Update lazy.nvim `keys` example to `<leader>a`.
  - Update commented `opts.keys` to `palette = "<leader>a"` and `toggle_agent = "<leader>A"`.
  - Update `:AvaReview` command row to `(default key: <leader>a)`.
  - Update `:AvaReview agent` command row to `(default key: <leader>A)` and hide list (`:q`, `<C-q>`, `<M-q>`, and `<leader>A`).
  - Update review-wide shortcut table row from `ga` to `<leader>A`.
- `docs/architecture.md`:
  - Update `plugin/ava-review.lua` row to `<leader>a`.
  - Update `ava-review` row to `palette = "<leader>a"` and `toggle_agent = "<leader>A"`.
  - Update `ava-review.agent` row hide list to `<leader>A`.
  - Update `ava-review.views.cheatsheet` row to `<leader>A`.
- `docs/decisions.md`:
  - Line 1049: `<leader>J` -> `<leader>a`.
  - Lines 1113, 1116, 1119, 1120, 1124: `ga` -> `<leader>A`.
  - Lines 1365-1367 & 1391: update four-tier convention ADR to state `palette = "<leader>a"` and `toggle_agent = "<leader>A"` are live (migrated in `JPR-4`) with zero non-conforming defaults.

- [ ] **Step 2: Verify zero stale default references in live files**

Run:
```bash
rg -n "<leader>J|\bga\b" crates/ lua/ plugin/ tests/ README.md AGENTS.md docs/architecture.md docs/decisions.md docs/protocol.md docs/skills.md docs/rules/ || true
```
Expected: Only intentional negative assertions in tests (`command_spec/surface.lua`, `session_shortcuts_spec.lua`, `agent_terminal_spec.lua`, `cheatsheet_spec.lua`) verifying `<leader>J` and `ga` stay unbound.

- [ ] **Step 3: Run full `just check`**

Run: `just check`
Expected: Formatting check, clippy, Rust tests, and all Lua specs pass with exit code 0.

- [ ] **Step 4: Commit Task 3**

```bash
git add AGENTS.md README.md docs/architecture.md docs/decisions.md
git commit -m "docs: update default leader shortcuts to <leader>a and <leader>A"
```
