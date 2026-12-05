# Four-Tier Shortcut Conventions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Codify `ava-review.nvim`'s binding four-tier Neovim shortcut convention in `AGENTS.md`, align `docs/decisions.md` and `docs/architecture.md` with the rule and full keymap audit, and guard `M.defaults.keys` and `plugin/ava-review.lua` with an automated Lua invariant spec.

**Architecture:** `AGENTS.md` holds the single canonical binding rule beside the Schema-to-TUI invariant. `docs/decisions.md` records the ADR, rationale, and codebase audit results (leaving `<leader>J` -> `<leader>a` and `ga` -> `<leader>A` to `JPR-4`), while `docs/architecture.md` documents `ava-review.keymaps` and the new spec. `tests/lua/shortcut_conventions_spec.lua` enforces the Tier 1 and Tier 2 defaults invariant plus `<Plug>` registration parity using pure validator helpers tested against both live plugin defaults and synthetic violation inputs.

**Tech Stack:** Markdown documentation, Lua (Neovim 0.11+ headless spec via `./scripts/test-lua.sh`), `just check`.

---

## File Structure

- **Modify:** `AGENTS.md` - add binding `## Keybinding / Shortcut Conventions` section immediately after `## Interactive Command Palette & Schema-to-TUI Invariant`.
- **Modify:** `docs/decisions.md` - append `## Four-tier Neovim shortcut convention` ADR documenting the rule, rationale, audit findings, `JPR-4` transition, `<M-s>` grandfathered note, and automated guard.
- **Modify:** `docs/architecture.md` - add `ava-review.keymaps` to the Neovim plugin module table and register `tests/lua/shortcut_conventions_spec.lua` under `## Tests`.
- **Create:** `tests/lua/shortcut_conventions_spec.lua` - self-tested invariant spec validating `ava-review.defaults.keys` and `plugin/ava-review.lua` against Tier 1, Tier 2, duplicate-binding, and `<Plug>(ava-review-*)` parity rules.

---

### Task 1: Add automated Lua shortcut-conventions invariant spec

**Files:**
- Create: `tests/lua/shortcut_conventions_spec.lua`

- [ ] **Step 1: Write `tests/lua/shortcut_conventions_spec.lua`**

Create `tests/lua/shortcut_conventions_spec.lua` with pure helpers (each `<= 45` lines, descriptive business-noun identifiers, no em dashes) and tests covering both live `ava-review.defaults.keys` / `plugin/ava-review.lua` and synthetic failing inputs:

```lua
-- Enforces the four-tier Neovim shortcut convention from AGENTS.md against
-- `ava-review.defaults.keys` and `plugin/ava-review.lua`: Tier 1 editor defaults stay
-- `g`-prefixed (or Vim bracket jumps `]x`/`[x`), Tier 2 `<leader>` defaults
-- stay restricted to explicitly approved panel/modal openers, no default keys
-- collide, and every default key has a matching `<Plug>(ava-review-*)` mapping.
local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local jpr = require("ava-review")

-- Only top-level panel/modal openers explicitly requested by the user may use
-- `<leader>` defaults (`palette` and `toggle_agent`, with JPR-4 migrating them
-- to `<leader>a` and `<leader>A`).
local APPROVED_LEADER_KEYS = {
    palette = true,
    toggle_agent = true,
}

local function sorted_key_names_from_table(key_map)
    local key_names = {}
    for key_name in pairs(key_map or {}) do
        key_names[#key_names + 1] = key_name
    end
    table.sort(key_names)
    return key_names
end

local function is_leader_prefix(lhs)
    local lower_lhs = lhs:lower()
    return lower_lhs:match("^<leader>") ~= nil or lower_lhs:match("^<localleader>") ~= nil
end

local function is_valid_leader_shortcut(lhs)
    return lhs:lower():match("^<leader>.+$") ~= nil
end

local function is_valid_editor_shortcut(lhs)
    if lhs == "gg" then
        return false
    end
    if lhs:match("^g[%a]$") ~= nil then
        return true
    end
    return lhs:match("^[%[%]][%a]$") ~= nil
end

local function key_name_to_plug_mapping(key_name)
    return "<Plug>(ava-review-" .. key_name:gsub("_", "-") .. ")"
end

local function validate_single_default_key(key_name, key_lhs, approved_leader_keys)
    if type(key_lhs) ~= "string" or key_lhs == "" then
        return ("default key %q must be a non-empty string"):format(key_name)
    end
    if is_leader_prefix(key_lhs) then
        if not approved_leader_keys[key_name] then
            return ("default key %q (%s) uses <leader> without explicit approval in APPROVED_LEADER_KEYS"):format(
                key_name,
                key_lhs
            )
        end
        if not is_valid_leader_shortcut(key_lhs) then
            return ("approved leader key %q (%s) must use <leader><key>"):format(key_name, key_lhs)
        end
        return nil
    end
    if not is_valid_editor_shortcut(key_lhs) then
        return ("default key %q (%s) must be g-prefixed (excluding gg) or a Vim bracket jump (]x/[x)"):format(
            key_name,
            key_lhs
        )
    end
    return nil
end

local function collect_default_key_violations(defaults_keys, approved_leader_keys)
    local violations = {}
    local seen_lhs_owner = {}
    for _, key_name in ipairs(sorted_key_names_from_table(defaults_keys)) do
        local key_lhs = defaults_keys[key_name]
        local entry_violation = validate_single_default_key(key_name, key_lhs, approved_leader_keys)
        if entry_violation then
            violations[#violations + 1] = entry_violation
        elseif seen_lhs_owner[key_lhs] then
            violations[#violations + 1] = ("duplicate default key %q shared by %q and %q"):format(
                key_lhs,
                seen_lhs_owner[key_lhs],
                key_name
            )
        else
            seen_lhs_owner[key_lhs] = key_name
        end
    end
    return violations
end

local function default_normal_map_lookup(lhs)
    return vim.fn.maparg(lhs, "n", false, true)
end

local function collect_plug_parity_violations(defaults_keys, lookup_normal_map)
    local lookup = lookup_normal_map or default_normal_map_lookup
    local violations = {}
    for _, key_name in ipairs(sorted_key_names_from_table(defaults_keys)) do
        local plug_lhs = key_name_to_plug_mapping(key_name)
        local plug_map = lookup(plug_lhs)
        if type(plug_map) ~= "table" or plug_map.lhs ~= plug_lhs then
            violations[#violations + 1] = ("missing Normal-mode %s mapping for default key %q"):format(
                plug_lhs,
                key_name
            )
        end
    end
    local palette_lhs = defaults_keys and defaults_keys.palette or nil
    if type(palette_lhs) == "string" and palette_lhs ~= "" then
        local palette_map = lookup(palette_lhs)
        if type(palette_map) ~= "table" or palette_map.rhs ~= "<Plug>(ava-review-palette)" then
            violations[#violations + 1] = ("plugin/ava-review.lua must bind %q to <Plug>(ava-review-palette)"):format(palette_lhs)
        end
    end
    return violations
end

local function contains_substring(items, needle)
    for _, item in ipairs(items) do
        if item:find(needle, 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function test_real_default_keys_satisfy_shortcut_conventions()
    local key_violations = collect_default_key_violations(jpr.defaults.keys, APPROVED_LEADER_KEYS)
    assert(
        #key_violations == 0,
        "jpr.defaults.keys broke AGENTS.md shortcut conventions:\n" .. table.concat(key_violations, "\n")
    )

    local plug_violations = collect_plug_parity_violations(jpr.defaults.keys)
    assert(
        #plug_violations == 0,
        "plugin/ava-review.lua broke default key <Plug> parity:\n" .. table.concat(plug_violations, "\n")
    )
end

local function test_validator_rejects_non_conforming_editor_and_leader_defaults()
    local bad_defaults = {
        palette = "<leader>a",
        toggle_agent = "<leader>A",
        unapproved_leader = "<leader>m",
        unapproved_localleader = "<localleader>x",
        bare_editor_key = "v",
        ctrl_editor_key = "<C-m>",
        meta_editor_key = "<M-s>",
        top_motion_collision = "gg",
        empty_key = "",
        comment = "gc",
        duplicate_comment = "gc",
    }
    local violations = collect_default_key_violations(bad_defaults, APPROVED_LEADER_KEYS)
    assert(contains_substring(violations, '"unapproved_leader"'), "rejects unapproved <leader> default")
    assert(contains_substring(violations, '"unapproved_localleader"'), "rejects <localleader> default")
    assert(contains_substring(violations, '"bare_editor_key"'), "rejects bare single-char editor default")
    assert(contains_substring(violations, '"ctrl_editor_key"'), "rejects <C-*> editor default")
    assert(contains_substring(violations, '"meta_editor_key"'), "rejects <M-*> editor default")
    assert(contains_substring(violations, '"top_motion_collision"'), "rejects gg collision")
    assert(contains_substring(violations, '"empty_key"'), "rejects empty default key")
    assert(contains_substring(violations, 'duplicate default key "gc"'), "rejects duplicate defaults")
    assert(not contains_substring(violations, '"palette"'), "allows approved <leader> palette opener")
    assert(not contains_substring(violations, '"toggle_agent"'), "allows approved <leader> agent opener")
end

local function test_validator_accepts_g_prefixed_bracket_jumps_and_jpr4_leader_targets()
    local valid_defaults = {
        palette = "<leader>a",
        toggle_agent = "<leader>A",
        comment = "gc",
        comment_mode = "gm",
        next_thread = "]t",
        prev_thread = "[t",
    }
    local violations = collect_default_key_violations(valid_defaults, APPROVED_LEADER_KEYS)
    assert(#violations == 0, "valid four-tier defaults pass: " .. table.concat(violations, "\n"))
end

local function test_plug_parity_validator_catches_missing_plug_and_palette_drift()
    local fake_defaults = {
        palette = "<leader>a",
        comment = "gc",
        missing_action = "gm",
    }
    local fake_maps = {
        ["<Plug>(ava-review-palette)"] = { lhs = "<Plug>(ava-review-palette)" },
        ["<Plug>(ava-review-comment)"] = { lhs = "<Plug>(ava-review-comment)" },
        ["<leader>a"] = { lhs = "<leader>a", rhs = "<Plug>(other)" },
    }
    local violations = collect_plug_parity_violations(fake_defaults, function(lhs)
        return fake_maps[lhs] or {}
    end)
    assert(contains_substring(violations, "<Plug>(ava-review-missing-action)"), "flags missing <Plug> mapping")
    assert(contains_substring(violations, 'bind "<leader>a" to <Plug>(ava-review-palette)'), "flags palette drift")
end

test_real_default_keys_satisfy_shortcut_conventions()
test_validator_rejects_non_conforming_editor_and_leader_defaults()
test_validator_accepts_g_prefixed_bracket_jumps_and_jpr4_leader_targets()
test_plug_parity_validator_catches_missing_plug_and_palette_drift()

print("shortcut_conventions_spec: ok")
```

- [ ] **Step 2: Run the new spec in headless Neovim**

Run: `nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua`
Expected: `shortcut_conventions_spec: ok` (exit code 0).

- [ ] **Step 3: Commit the invariant spec**

```bash
git add tests/lua/shortcut_conventions_spec.lua
git commit -m "test(keymaps): enforce four-tier shortcut conventions on default keys"
```

---

### Task 2: Codify the binding shortcut convention in `AGENTS.md`

**Files:**
- Modify: `AGENTS.md` (insert `## Keybinding / Shortcut Conventions` immediately after `## Interactive Command Palette & Schema-to-TUI Invariant`, right before `## Documentation`)

- [ ] **Step 1: Edit `AGENTS.md` to add `## Keybinding / Shortcut Conventions`**

Add the following section immediately after line 67 (between `## Interactive Command Palette & Schema-to-TUI Invariant` and `## Documentation`):

```markdown
## Keybinding / Shortcut Conventions

**This four-tier convention is binding for every new or modified Neovim keybinding.**

1. **Editor buffers (`g`-prefix by default):** Shortcuts active in editable
   review buffers (changed files, split base buffers, non-changed worktree
   files, and review-wide session shortcuts bound across review buffers) MUST
   be `g`-prefixed (short for GitHub, e.g., `gc`, `gC`, `gf`, `gp`, `gF`, `gv`,
   `gt`, `gS`, `gs`, `gP`; never `gg`) to avoid colliding with user Neovim
   bindings. Standard Vim bracket-jump pairs (`]x` / `[x`, currently `]t` /
   `[t`) are the only non-`g` editor navigation exception. Every editor or
   session default MUST live in `M.defaults.keys` (`lua/ava-review/init.lua`), route
   through a `<Plug>(ava-review-*)` mapping (`plugin/ava-review.lua`), and remain remappable
   or disableable (`false`) via `setup({ keys = ... })`.
2. **Leader-key shortcuts (`<leader>`):** Reserved strictly for opening panels
   or modals for only the most common interactions: the Command Palette and the
   Agent Panel (currently `palette = "<leader>J"` and `toggle_agent = "ga"`,
   with `JPR-4` migrating them to `<leader>a` and `<leader>A`). **Never assume
   or invent new `<leader>` shortcuts:** adding or changing any `<leader>`
   default MUST be explicitly requested by the user.
3. **Non-editing menus, diff sidebar, stream, conversation, and popups (bare
   single keys):** In read-only surfaces where editing is disabled
   (`modifiable = false`, such as the PR sidebar panel, full diff stream, PR
   conversation view, floating thread popup, cheatsheet, confirmation/auth
   modals, submit preview modal, and wizard menus), bare single-character
   shortcuts (like `v`, `o`, `u`, `r`, `a`, `c`, `e`, `d`, `R`, `p`, `s`, `?`,
   `q`, `1`/`2`/`3`, plus `j`/`k`/`h`/`l`) are allowed for file, menu, and diff
   exploration because the plugin owns input there. Standard Vim
   navigation/fold keys (`]f`/`[f`, `]h`/`[h`, `zo`/`zc`/`za`) and review-wide
   `g`-prefixed shortcuts may also be bound alongside them where helpful.
4. **Modal and text-input actions (`<C-*>`):** Control-based shortcuts
   (`<C-*>`, e.g., `<C-s>` save/submit, `<C-g>` flip comment destination,
   `<C-g>s` insert suggestion fence, `<C-j>`/`<C-k>` move palette selection
   while typing, `<C-u>` clear filter input) are reserved for actions performed
   inside a modal or editable text-input box (toggling a mode, saving/sending a
   comment, manipulating filter/input state). Standard modal confirm, back,
   pane-switch, cancel, and completion controls (`<CR>`, `<Tab>`, `<S-Tab>`,
   `<C-w>*`, Normal-mode `q`/`<Esc>`, and Vim `<C-x><C-o>` omnifunc) remain
   standard. Note: `<M-s>` in the compose float (one-shot alternate-destination
   submit) is a grandfathered legacy companion to `<C-s>`; all new modal and
   text-input actions MUST use `<C-*>`.

- Automated enforcement: `tests/lua/shortcut_conventions_spec.lua` checks
  `M.defaults.keys` and `plugin/ava-review.lua` against Tiers 1 and 2 on every
  `just check` run (see [`docs/decisions.md`](docs/decisions.md#four-tier-neovim-shortcut-convention)).
```

- [ ] **Step 2: Verify `AGENTS.md` has no em dashes and links resolve**

Run: `rg "—" AGENTS.md` (expected: no matches, exit code 1).

- [ ] **Step 3: Commit `AGENTS.md`**

```bash
git add AGENTS.md
git commit -m "docs(agents): codify four-tier Neovim shortcut conventions"
```

---

### Task 3: Align `docs/decisions.md` and `docs/architecture.md`

**Files:**
- Modify: `docs/decisions.md` (append `## Four-tier Neovim shortcut convention` at the end of the file)
- Modify: `docs/architecture.md` (add `ava-review.keymaps` to the Neovim plugin module table and register `tests/lua/shortcut_conventions_spec.lua` in `## Tests`)

- [ ] **Step 1: Append the ADR to `docs/decisions.md`**

Append the following section to the end of `docs/decisions.md`:

```markdown

## Four-tier Neovim shortcut convention

**Decision.** Neovim keybindings in `ava-review.nvim` follow a binding four-tier
convention codified in `AGENTS.md`: (1) editable review buffers and review-wide
session defaults (`M.defaults.keys` in `lua/ava-review/init.lua`, wired via
`lua/ava-review/keymaps.lua` to `<Plug>(ava-review-*)` mappings in `plugin/ava-review.lua`) use
`g`-prefixed shortcuts (`gc`, `gC`, `gf`, `gp`, `gF`, `gv`, `gt`, `gS`, `gs`,
`gP`; never `gg`), with standard Vim bracket-jump pairs (`]x` / `[x`, currently
`]t` / `[t`) as the only non-`g` editor navigation exception; (2) `<leader>`
defaults are reserved strictly for top-level panel/modal openers explicitly
requested by the user (Command Palette and Agent Panel: currently
`palette = "<leader>J"` and `toggle_agent = "ga"`, with `JPR-4` migrating them
to `<leader>a` and `<leader>A`); (3) read-only non-editing surfaces
(`modifiable = false`: sidebar panel, diff stream, PR conversation, thread
popup, cheatsheet, confirm/auth modals, submit preview, wizard menus) allow
bare single-character shortcuts (`v`, `o`, `u`, `r`, `a`, `c`, `e`, `d`, `R`,
`p`, `s`, `+`, `X`, `?`, `q`, `1`/`2`/`3`, `j`/`k`/`h`/`l`) alongside Vim
fold/bracket jumps and review-wide `g`-prefixed keys; and (4) actions inside
modals and editable text-input boxes use `<C-*>` chords (`<C-s>`, `<C-g>`,
`<C-g>s`, `<C-j>`, `<C-k>`, `<C-u>`, plus standard `<CR>`, `<Tab>`, `<S-Tab>`,
`<C-w>*`, Normal-mode `q`/`<Esc>`, and `<C-x><C-o>`).

**Why.** Editable review buffers are real worktree files where users rely on
their own Neovim bindings, so single-key actions would collide with editing
commands and ad-hoc `<leader>` defaults would silently shadow personal leader
maps. Grouping editor actions under `g` (short for GitHub) keeps the surface
predictable and remappable while reserving `<leader>` strictly for the highest
frequency modal/panel entry points. Read-only plugin surfaces own input
completely, so bare keys maximize exploration speed without risking edits, and
`<C-*>` chords work seamlessly inside Insert-mode modals and prompts.

**Consequences.** A full audit of every keymap module (`plugin/ava-review.lua`,
`lua/ava-review/init.lua`, `lua/ava-review/keymaps.lua`, sidebar, stream, conversation,
popup, cheatsheet, confirm, auth modal, submit modal, reply history, compose
editor, palette, wizard steppers, panel input, agent terminal, and
`crates/cli-tui/src/runner/keys.rs`) confirmed zero non-conforming editor
defaults outside `JPR-4`'s planned `<leader>a`/`<leader>A` migration. The
compose float's existing `<M-s>` one-shot alternate-destination submit is
preserved as a grandfathered companion to `<C-s>`, while new modal/text-input
actions must use `<C-*>`. `tests/lua/shortcut_conventions_spec.lua` enforces
Tier 1, Tier 2, duplicate-default checks, and `<Plug>(ava-review-*)` parity on every
`just check` while leaving user `setup({ keys = ... })` overrides unrestricted.

**Revisit when.** A third top-level panel or modal opener is explicitly
requested for a `<leader>` default by the user (which requires updating both
`AGENTS.md` and `APPROVED_LEADER_KEYS` in
`tests/lua/shortcut_conventions_spec.lua`).
```

- [ ] **Step 2: Update `docs/architecture.md`**

In `docs/architecture.md`:
1. Add a row for `ava-review.keymaps` (`lua/ava-review/keymaps.lua`) right after `ava-review` in the `## The Neovim plugin` module table, noting that default bindings follow the four-tier convention in `AGENTS.md` and [`decisions.md`](decisions.md#four-tier-neovim-shortcut-convention).
2. Add `tests/lua/shortcut_conventions_spec.lua` to the list of Lua specs in `## Tests` and note that it enforces the four-tier shortcut convention and `<Plug>(ava-review-*)` parity.

- [ ] **Step 3: Run full `just check` and verify zero em dashes**

Run: `just check && (rg "—" AGENTS.md docs/decisions.md docs/architecture.md tests/lua/shortcut_conventions_spec.lua || true)`
Expected: `just check` passes completely (fmt-check, clippy, Rust tests, all Lua specs including `shortcut_conventions_spec.lua`), and `rg` finds zero em dashes in touched files.

- [ ] **Step 4: Commit documentation updates**

```bash
git add docs/decisions.md docs/architecture.md
git commit -m "docs: align decisions and architecture with four-tier shortcut conventions"
```

---

### Task 4: Post-implementation mandatory reviews and walkthrough archival

- [ ] **Step 1:** Run `/avandar-code-review` across `main...HEAD`, fix any findings, verify `just check` passes, and commit any review fixes.
- [ ] **Step 2:** Run full `/diff-review` (Initial mode, never walkthrough-only mode) so `.difit/` holds the transcript, guides, summary, test plan, and walkthrough.
- [ ] **Step 3:** Copy `.difit/<stem>-walkthrough.md` to `docs/code-walkthroughs/2026-12-03_jpr-6-shortcut-conventions.md`, commit it, verify `git status` is clean, and call `worker_done`.
