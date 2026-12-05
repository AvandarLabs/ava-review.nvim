# Shortcut Conventions Rule and Keymap Audit Design

## Intent and Why

`ava-review.nvim` binds shortcuts across four distinct UI contexts: editable review buffers, global/top-level modal openers, read-only exploration views (sidebar, stream, conversation, popups, menus), and interactive modals or text-input boxes. Until now, the conventions separating these contexts were implicit. Without an explicit binding rule in `AGENTS.md` and an automated guard over `M.defaults.keys`, upcoming tasks (`JPR-4`, `JPR-5`, `JPR-8`, `JPR-10`) and future coding agents could invent ad-hoc `<leader>` shortcuts, bind bare single keys in editable buffers, or pick inconsistent prefixes inside modals and text inputs.

`JPR-6` codifies the four-tier shortcut convention as a binding agent rule in `AGENTS.md`, aligns `docs/decisions.md` and `docs/architecture.md`, records a complete audit of every existing keymap across the plugin, and adds a Lua invariant spec guarding `M.defaults.keys` and `plugin/ava-review.lua`.

## Goals, Non-Goals, and Anti-Goals

- **Goals:**
  - Add a clear, binding `## Keybinding / Shortcut Conventions` section in `AGENTS.md` alongside `## Interactive Command Palette & Schema-to-TUI Invariant`, codifying all four shortcut tiers.
  - Document the convention, rationale, and full codebase audit in `docs/decisions.md` and align `docs/architecture.md`.
  - Audit every existing plugin-default keybinding across `plugin/ava-review.lua`, `lua/ava-review/init.lua`, `lua/ava-review/keymaps.lua`, sidebar, stream, conversation, popups, modals, text inputs, agent terminal, and CLI TUI.
  - Add `tests/lua/shortcut_conventions_spec.lua` to enforce Tier 1 (`g`-prefix and Vim bracket-jump defaults), Tier 2 (strict `<leader>` allowlist), duplicate-key checks, and `<Plug>(ava-review-*)` registration parity on every `just check`.
- **Non-Goals:**
  - Migrating `keys.palette` from `<leader>J` to `<leader>a` or `keys.toggle_agent` from `ga` to `<leader>A` (explicitly owned by `JPR-4`, the next task in the queue).
  - Adding a new standalone comment-mode toggle shortcut (owned by `JPR-5`) or stream `h`/`<Left>` fold collapse (owned by `JPR-8`).
  - Changing the existing compose-modal `<M-s>` one-shot alternate-destination submit key, which is an intentional documented companion to `<C-s>`.
  - Restricting user overrides in `setup({ keys = ... })`: users may remap or disable any configurable shortcut freely.
- **Anti-Goals:**
  - Adding a runtime validator in production Lua modules (`lua/ava-review/keymaps.lua`): the invariant applies to plugin defaults and belongs in tests (mirroring `crates/ava-review/tests/dependency_rule.rs`).
  - Duplicating the full four-tier rule across multiple separate `docs/rules/` files where copies can drift from `AGENTS.md`.

## Approaches Considered

1. **Canonical rule in `AGENTS.md` + ADR in `docs/decisions.md` + `docs/architecture.md` alignment + automated Lua invariant spec (`tests/lua/shortcut_conventions_spec.lua`) (Chosen):**
   - Keeps one binding source of truth in `AGENTS.md` right beside the Schema-to-TUI invariant.
   - Records the architectural rationale and full codebase audit in `docs/decisions.md` and updates `docs/architecture.md` so contributors and agents can discover the invariant and its test.
   - Mirrors `crates/ava-review/tests/dependency_rule.rs`: a self-tested spec enforces the invariant on real plugin defaults with zero production runtime overhead and without interfering with `JPR-4` or user overrides.
2. **Documentation only (`AGENTS.md` and `docs/decisions.md`), no automated test:**
   - Smaller diff, but every other binding invariant in `AGENTS.md` (dependency rule, Schema-to-TUI completeness, bright ANSI theme) is enforced by automated tests in `just check`. Leaving default keymaps unguarded risks silent regressions.
3. **Separate `docs/rules/neovim-keymaps.md` plus a runtime validator in `lua/ava-review/keymaps.lua`:**
   - Adds dead production code (users can override `setup({ keys = ... })` to any key, including `<leader>` keys) and duplicates the rule outside `AGENTS.md`.

## Four-Tier Shortcut Convention

1. **Tier 1 - Editor buffers (`g`-prefix by default):**
   - Shortcuts active in editable review buffers (changed files, split base buffers, non-changed worktree files, and review-wide session shortcuts bound across review buffers) MUST be `g`-prefixed (short for GitHub, e.g., `gc`, `gC`, `gf`, `gp`, `gF`, `gv`, `gt`, `gS`, `gs`, `gP`; never `gg`) to avoid colliding with user Neovim bindings.
   - Standard Vim bracket-jump pairs (`]x` / `[x`, currently `]t` / `[t`) are the only non-`g` editor navigation exception.
   - Every editor/session default MUST live in `M.defaults.keys` (`lua/ava-review/init.lua`), route through a `<Plug>(ava-review-*)` mapping (`plugin/ava-review.lua`), and remain remappable or disableable via `setup({ keys = ... })` (`false`).
2. **Tier 2 - Leader-key shortcuts (`<leader>`):**
   - Reserved strictly for opening panels or modals for only the most common interactions: the Command Palette and the Agent Panel (currently `palette = "<leader>J"` and `toggle_agent = "ga"`, with `JPR-4` migrating them to `<leader>a` and `<leader>A`).
   - **Never assume or invent new `<leader>` shortcuts:** adding or changing any `<leader>` default MUST be explicitly user-request driven.
3. **Tier 3 - Non-editing menus, diff sidebar, stream, conversation, and popups (bare single keys):**
   - In read-only surfaces where editing is disabled (`modifiable = false`, such as the PR sidebar panel, full diff stream, PR conversation view, floating thread popup, cheatsheet, confirmation/auth modals, submit preview modal, and wizard menus), bare single-character shortcuts (such as `v`, `o`, `u`, `r`, `a`, `c`, `e`, `d`, `R`, `p`, `s`, `+`, `X`, `?`, `q`, `1`/`2`/`3`, and `j`/`k`/`h`/`l`) are allowed for file, menu, and diff exploration because the plugin owns input there.
   - Standard Vim navigation/fold keys (`]f`/`[f`, `]h`/`[h`, `zo`/`zc`/`za`) and review-wide `g`-prefixed shortcuts may also be bound on read-only surfaces for muscle-memory consistency.
4. **Tier 4 - Modal and text-input actions (`<C-*>`):**
   - Control-based shortcuts (`<C-*>`, e.g., `<C-s>` save/submit, `<C-g>` flip comment destination, `<C-g>s` insert suggestion fence, `<C-j>`/`<C-k>` move palette selection while typing, `<C-u>` clear filter input) are reserved for actions performed inside a modal or editable text-input box (toggling a mode, saving/sending a comment, manipulating filter/input state).
   - Standard modal confirm/back/pane/cancel/completion controls (`<CR>`, `<Tab>`, `<S-Tab>`, `<C-w>*`, Normal-mode `q`/`<Esc>`, and Vim `<C-x><C-o>` omnifunc) remain standard.
   - Grandfathered exception: `<M-s>` in the compose float (one-shot submit to the alternate destination without toggling the sticky `<C-g>` default) is preserved for backwards compatibility; all **new** modal and text-input actions MUST use `<C-*>`.

## Existing Codebase Keymap Audit

Every file defining keymaps (`plugin/ava-review.lua`, 16 Lua modules under `lua/ava-review/`, and `crates/cli-tui/src/runner/keys.rs`) was audited against the four tiers:

| Surface | Files | Current Defaults | Tier & Audit Verdict |
| --- | --- | --- | --- |
| Global palette opener | `plugin/ava-review.lua`, `lua/ava-review/init.lua`, `lua/ava-review/keymaps.lua` | `palette = "<leader>J"` | Tier 2: conforms (`JPR-4` migrates to `<leader>a`) |
| Editor & review-wide defaults | `lua/ava-review/init.lua`, `lua/ava-review/keymaps.lua`, `plugin/ava-review.lua`, `lua/ava-review/views/diff/init.lua`, `lua/ava-review/views/main_window.lua` | `gc`, `gC`, `gf`, `gp`, `gF`, `gv`, `gt`, `gS`, `gs`, `gP`, `ga`; `]t`, `[t` | Tier 1: all 11 action keys are `g`-prefixed (`ga` migrates to Tier 2 `<leader>A` in `JPR-4`); `]t`/`[t` are standard Vim bracket jumps. **Zero non-conforming editor defaults.** |
| Agent terminal buffer | `lua/ava-review/agent/terminal.lua` | Configured `keys.toggle_agent`, `keys.toggle_panel`, plus user's own `toggleterm` `open_mapping` when loaded | Tier 1 / user integration: conforms (no invented defaults) |
| PR sidebar panel (`modifiable = false`) | `lua/ava-review/views/panel/keymaps.lua` | `j`/`k`/`h`/`l`/`gg`/`G`/arrows, `<CR>`, `<LeftMouse>`, `o`, `v`, `u`, `r`, `a`, `?`, horizontal no-ops, plus session `g*` keys | Tier 3: conforms |
| Full diff stream (`modifiable = false`) | `lua/ava-review/views/stream/navigation.lua` | `<CR>`, `<2-LeftMouse>`, `v`, `]f`/`[f`, `]h`/`[h`, `zo`/`zc`/`za`, `?`, plus `bind_buffer_keys` | Tier 3: conforms |
| PR conversation (`modifiable = false`) | `lua/ava-review/views/conversation/actions.lua` | `c`, `r`, `e`, `d`, `p`, `s`, `+`, `X`, `q`, `?`, `<LeftMouse>`, plus session `g*` and `gF` | Tier 3: conforms |
| Floating thread popup (`modifiable = false`) | `lua/ava-review/comments/popup/actions.lua` | `q`, `<Esc>`, `R`, `+`, `d`, `X`, `r`, `e`, `p`, `s`, `<LeftMouse>` | Tier 3: conforms |
| Cheatsheet (`modifiable = false`) | `lua/ava-review/views/cheatsheet.lua` | `q`, `<Esc>`, `?`, `<LeftMouse>` | Tier 3: conforms |
| Confirm, auth, wizard menu, CLI menu | `lua/ava-review/views/confirm.lua`, `lua/ava-review/auth/modal.lua`, `lua/ava-review/tui/wizard/step_menu.lua`, `crates/cli-tui/src/runner/keys.rs` | `j`/`k`/`gg`/`G`/`h`/`l`/arrows/`<CR>`/`<Tab>`/`<S-Tab>`/`q`/`<Esc>`/`<LeftMouse>` | Tier 3: conforms |
| Submit review preview & summary editor | `lua/ava-review/views/submit.lua` | Preview (`modifiable = false`): `1`/`2`/`3`, `e`, `<CR>`, `<C-s>`, `q`/`<Esc>`, `<LeftMouse>`; Summary editor: `<C-s>` (Normal/Insert), `q`/`<Esc>` (Normal) | Tier 3 (preview) + Tier 4 (actions/editor): conforms |
| Docked reply history (`modifiable = false`) | `lua/ava-review/comments/reply_history.lua` | `<Tab>`, `<C-w>j`, `q`/`<Esc>`, `<C-s>` | Tier 3 + Tier 4: conforms |
| Command Palette & text inputs | `lua/ava-review/tui/wizard/palette.lua`, `lua/ava-review/tui/wizard/step_text.lua`, `lua/ava-review/views/panel_input.lua`, `crates/cli-tui/src/runner/keys.rs` | Palette Insert: `<C-j>`, `<C-k>`, `<C-u>`, `<CR>`, `<Tab>`, `<S-Tab>`, `<Esc>` (`<C-c>` in CLI); Palette Normal: `j`/`k`/`gg`/`G`/`l`/`h`/`<C-j>`/`<C-k>`/`<C-u>`/`q`/`<Esc>`; Text inputs: `<CR>`, `<Tab>`, `<S-Tab>`, Normal `q`/`<Esc>` | Tier 4: conforms |
| Comment compose float | `lua/ava-review/comments/compose/editor.lua` | `<C-s>`, `<C-g>`, `<C-g>s`, `<C-x><C-o>`, `<Tab>`/`<C-w>k`, Normal `q`/`<Esc>`, plus `<M-s>` (alternate-destination one-shot save) | Tier 4: conforms (`<M-s>` noted as grandfathered legacy companion to `<C-s>`) |

Because zero existing editor defaults violate the convention outside `JPR-4`'s scope, no production Lua keymaps require remapping in `JPR-6`.

## Automated Invariant Enforcement Design

Add `tests/lua/shortcut_conventions_spec.lua` (automatically executed by `./scripts/test-lua.sh` and `just check`):

- Defines an `APPROVED_LEADER_KEYS` allowlist (`{ palette = true, toggle_agent = true }`) matching Tier 2 (covering both the current `<leader>J`/`ga` defaults and `JPR-4`'s upcoming `<leader>a`/`<leader>A` migration without breaking either).
- Pure helper `collect_default_key_violations(defaults_keys, approved_leader_keys)` returns a sorted list of violation strings if any entry in `defaults_keys`:
  1. Has a missing, non-string, or empty LHS.
  2. Collides with another entry's LHS (duplicate default binding).
  3. Starts with `<leader>` (case-insensitive) while its key name is not in `approved_leader_keys`.
  4. Is not `<leader>...` and is neither a valid Tier 1 `g`-prefixed binding (`^g[%a]$`, excluding `gg`) nor a standard Vim bracket-jump (`^[%[%]][%a]$`).
- Pure helper `collect_plug_parity_violations(defaults_keys)` checks that:
  1. Every key name in `defaults_keys` has its corresponding `<Plug>(ava-review-<kebab-name>)` mapping defined in Normal mode after loading `plugin/ava-review.lua`.
  2. `plugin/ava-review.lua` binds `defaults_keys.palette` in Normal mode to `<Plug>(ava-review-palette)`.
- Verifies both:
  - **Live workspace assertions:** `ava-review.defaults.keys` and `plugin/ava-review.lua` produce zero violations.
  - **Synthetic negative assertions:** the validator catches unapproved `<leader>` keys, bare single-character editor keys, `<C-*>`/`<M-*>` editor keys, `gg`, duplicate defaults, empty defaults, and allows approved `<leader>` openers, `g`-prefixed keys (such as future `gm`), and Vim bracket jumps (`]t`/`[t`).

## Documentation Updates

- `AGENTS.md`: add `## Keybinding / Shortcut Conventions` immediately after `## Interactive Command Palette & Schema-to-TUI Invariant`, codifying all four tiers, the `JPR-4` transition note, the `<M-s>` legacy note, and the `tests/lua/shortcut_conventions_spec.lua` guard.
- `docs/decisions.md`: append `## Four-tier Neovim shortcut convention` (Decision / Why / Consequences / Revisit when) capturing the convention, the full codebase audit outcome, and the automated invariant spec.
- `docs/architecture.md`: add `ava-review.keymaps` to the Neovim plugin module table (noting that defaults follow the four-tier convention in `AGENTS.md` and `docs/decisions.md`) and list `tests/lua/shortcut_conventions_spec.lua` in the `## Tests` section.
