# Four-Tier Neovim Shortcut Conventions and Automated Default-Keybinding Checks

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>2</td><td>Insertions (+)</td><td>272</td></tr>
> <tr><td>Added</td><td>1</td><td>Deletions (-)</td><td>0</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+272</td></tr>
> </table>

</small>

## 1. Purpose

`ava-review.nvim` binds keyboard shortcuts across four Neovim contexts: editable review files, top-level openers for high-frequency panels or modals, read-only exploration views, and interactive modals or text inputs (with the companion terminal CLI sharing the palette and menu controls). Until now those conventions were informal, so new features could accidentally claim unrequested `<leader>` shortcuts, bind bare single-character keys inside editable files where they collide with Vim editing commands, or introduce inconsistent modifier shortcuts inside modals and text inputs.

This change:

- Codifies the four-tier Neovim shortcut convention as a mandatory project rule for contributors and coding agents.
- Audits all existing Neovim and terminal CLI shortcuts against the four tiers and records the findings and policy rationale in project documentation.
- Adds an automated headless Neovim<sup>G9</sup> test that rejects non-conforming default keybindings, duplicate defaults, and missing remappable `<Plug>` mappings during repository checks.

## 2. Background technical context

```text
plugin/
└── jpr.lua
lua/ava-review/
├── init.lua
└── keymaps.lua
crates/
└── cli-tui/
scripts/
└── test-lua.sh
```

<small>

| Unit | What it is |
| --- | --- |
| `plugin/ava-review.lua` | Neovim startup script that registers `:AvaReview`, defines every remappable `<Plug>(ava-review-*)` action target, and binds `<leader>J` to `<Plug>(ava-review-palette)` when unbound. `lua/ava-review/keymaps.lua` wires shortcuts to these targets. |
| `lua/ava-review/init.lua` | Main plugin module (returned as `ava-review`, exporting table `M`) holding built-in defaults in `M.defaults.keys` and user-merged settings in `M.config`. It passes `M.config` to `lua/ava-review/keymaps.lua`. |
| `lua/ava-review/keymaps.lua` | Runtime keymap helpers wiring enabled `M.config.keys` entries to `<Plug>(ava-review-*)` targets across the Command Palette<sup>G4</sup>, review-wide session shortcuts<sup>G13</sup>, diff buffers, and non-changed worktree files<sup>G10</sup>. Entries set to `false` or `""` are skipped. |
| `crates/cli-tui` | Rust terminal UI crate for the `ava-review` CLI's Command Palette<sup>G4</sup> and wizard steppers<sup>G15</sup>. Its `src/runner/keys.rs` maps terminal key events to palette, menu, and text-input actions. |
| `scripts/test-lua.sh` | Headless Neovim<sup>G9</sup> test runner (`-u NONE -i NONE`) that executes every `tests/lua/*_spec.lua` file. `just test-lua` and `just check` invoke it automatically. |

</small>

## 3. Shape of the solution

This change establishes one canonical four-tier Neovim keybinding rule in `AGENTS.md`, documents the rationale and codebase audit in `docs/decisions.md` (with module and test pointers in `docs/architecture.md`), and enforces the plugin's built-in default keybindings (editable-buffer and `<leader>` defaults, plus `<Plug>(ava-review-*)` parity) automatically inside `./scripts/test-lua.sh` (`just check`) with zero changes to runtime Lua or Rust code.

The four tiers assign key prefixes by where the shortcut is active and what role it plays:

1. **Editable review buffers (`g`-prefix by default):** Shortcuts active in editable review files (changed files and non-changed worktree files<sup>G10</sup>), read-only split-diff base buffers, and review-wide session shortcuts<sup>G13</sup> bound across review buffers use a two-key `g`-prefix (`g` plus one letter, short for GitHub, excluding `gg`), with standard Vim bracket-jump pairs<sup>G2</sup> (`]x` and `[x`, currently `]t` and `[t` for next and previous review thread) as the sole non-`g` editor navigation exception. Every editor or session default shortcut lives in `M.defaults.keys` inside `lua/ava-review/init.lua`, routes through a `<Plug>(ava-review-*)` mapping in `plugin/ava-review.lua`, and remains remappable or disableable (`false`) in `setup({ keys = ... })`.
2. **Leader-key shortcuts (`<leader>`):** Reserved strictly for opening the highest-frequency panels or modals explicitly requested by the user: the Command Palette<sup>G4</sup> (`palette`, currently `<leader>J`) and the Agent Panel<sup>G1</sup>, a toggleable Neovim terminal running the coding agent (`toggle_agent`, currently `ga` under Tier 1 and scheduled to move to `<leader>A` alongside `palette` moving to `<leader>a` in follow-up ticket `JPR-4`). Contributors and coding agents must never invent new `<leader>` defaults.
3. **Read-only non-editing surfaces (bare single keys):** Buffers with `modifiable = false` (the PR sidebar panel<sup>G12</sup>, full diff stream<sup>G8</sup>, PR conversation view<sup>G11</sup>, floating thread popup<sup>G7</sup>, cheatsheet<sup>G3</sup>, confirmation and authentication modals, submit preview<sup>G14</sup>, and wizard menus<sup>G15</sup>) allow bare single-character shortcuts for file, comment, and menu exploration (such as `v` to toggle viewed, `o` to open, `u` to filter to unviewed files, `r`/`e`/`d` to reply, edit, or delete, `R` to resolve, `?` for the cheatsheet, `q` to close, and `1`/`2`/`3` to pick a review action) alongside Vim fold or bracket jumps<sup>G2</sup> and review-wide `g`-prefixed shortcuts.
4. **Modals and editable text-input boxes (`<C-*>`):** Actions performed inside modals or editable floating text-input windows use Control chords<sup>G6</sup> (such as `<C-s>` to save or submit, `<C-g>` to switch a comment's destination between GitHub and the local coding agent, `<C-g>s` to insert a GitHub suggestion block, `<C-j>`/`<C-k>` to move palette selection while typing, and `<C-u>` to clear a filter input), alongside standard confirm, back, window-switch, cancel, and omni-completion controls (`<CR>`, `<Tab>`, `<S-Tab>`, `<C-w>*`, Normal-mode `q`/`<Esc>`, and `<C-x><C-o>`). The comment compose float's<sup>G5</sup> existing `<M-s>` shortcut (which saves a single comment to the opposite destination without changing the `<C-g>` toggle) is preserved as a grandfathered companion to `<C-s>`; all new modal and text-input actions must use `<C-*>`.

Auditing every file that registers keymaps (`plugin/ava-review.lua`, 16 Lua modules under `lua/ava-review/`, and `crates/cli-tui/src/runner/keys.rs`) confirmed that every existing Tier 1, Tier 2, Tier 3, and CLI shortcut already conforms (with `palette = "<leader>J"` and `toggle_agent = "ga"` valid both today and after follow-up ticket `JPR-4` moves them to `<leader>a` and `<leader>A`), and that the compose float's<sup>G5</sup> `<M-s>` is the sole legacy non-`<C-*>` modal shortcut, kept grandfathered. As a result, no runtime keybindings changed.

To prevent non-conforming default keybindings from slipping past review, `tests/lua/shortcut_conventions_spec.lua` loads `plugin/ava-review.lua` and `lua/ava-review/init.lua` and validates `ava-review.defaults.keys` directly (never `ava-review.config.keys`, so user overrides in `setup({ keys = ... })` remain unrestricted).

**File: `tests/lua/shortcut_conventions_spec.lua`**

```lua {1-4,8-9,15,20}
local APPROVED_LEADER_KEYS = {
    palette = true,
    toggle_agent = true,
}
...
local function validate_single_default_key(key_name, key_sequence, approved_leader_keys)
    ...
    if is_leader_prefix(key_sequence) then
        if not approved_leader_keys[key_name] then
            return ("default key %q (%s) uses <leader> without explicit approval in APPROVED_LEADER_KEYS"):format(
                key_name,
                key_sequence
            )
        end
        if key_sequence:lower():match("^<leader>.+$") == nil then
            return ("approved leader key %q (%s) must use <leader><key>"):format(key_name, key_sequence)
        end
        return nil
    end
    if not is_valid_editor_shortcut(key_sequence) then
        return ("default key %q (%s) must be g-prefixed (excluding gg) or a Vim bracket jump (]x/[x)"):format(
            key_name,
            key_sequence
        )
    end
    return nil
end
```

Before checking the prefix rules shown above, `validate_single_default_key` rejects empty or non-string defaults; `is_leader_prefix` flags both `<leader>` and `<localleader>` (requiring `<leader><key>` on allowlisted keys), and `is_valid_editor_shortcut` accepts only `g` plus one ASCII letter (excluding `gg`) or `[`/`]` plus one ASCII letter. `collect_default_key_violations` runs `validate_single_default_key` over sorted key names in `ava-review.defaults.keys` and flags duplicate sequences across entries. `collect_plug_parity_violations` converts each snake_case key name to kebab-case (`toggle_agent` to `<Plug>(ava-review-toggle-agent)`) to verify that `plugin/ava-review.lua` defines every Normal-mode `<Plug>` mapping, and checks that `plugin/ava-review.lua` maps the startup sequence in `ava-review.defaults.keys.palette` (currently `<leader>J`) to `<Plug>(ava-review-palette)` so startup bindings cannot drift from `lua/ava-review/init.lua`. Both validators also run against synthetic failing inputs (and `collect_default_key_violations` runs against a synthetic passing set as well) so a broken rule check cannot pass silently.

Decisions:

- **Enforce the Tier 1 (`g`-prefix) and Tier 2 (`<leader>`) default-keybinding rules in a standalone Lua test (`tests/lua/shortcut_conventions_spec.lua`) rather than a runtime validator in `lua/ava-review/keymaps.lua`.** Runtime validation was rejected because users may override `setup({ keys = ... })` to any sequence (including `<leader>` maps) and only the plugin's built-in defaults are constrained by the convention.
- **Keep the canonical four-tier shortcut convention in `AGENTS.md` with its rationale in `docs/decisions.md` and pointers in `docs/architecture.md` rather than adding a separate `docs/rules/` file.** Duplicating the four tiers into another rules document was rejected to avoid drift between two copies of the same policy.
- **Allow both the Command Palette<sup>G4</sup> (`palette`) and Agent Panel<sup>G1</sup> (`toggle_agent`) keys in the test's `<leader>` allowlist (`APPROVED_LEADER_KEYS`) while leaving their current defaults (`<leader>J` and `ga`) unchanged.** Migrating `<leader>J` to `<leader>a` and `ga` to `<leader>A` was deferred because follow-up ticket `JPR-4` owns that user-facing shortcut change, while allowlisting both openers now lets `JPR-4` pass the shortcut-conventions test without weakening `<leader>` enforcement.
- **Preserve the comment compose float's<sup>G5</sup> existing `<M-s>` shortcut (saving one comment to the opposite GitHub or local-agent destination without changing the `<C-g>` toggle) as a grandfathered companion to `<C-s>`, while requiring `<C-*>` for new modal actions.** Removing or remapping `<M-s>` was rejected because it would silently break an existing documented Normal- and Insert-mode shortcut outside this task's scope.

Not handled:

- Migrating `M.defaults.keys.palette` from `<leader>J` to `<leader>a` and `M.defaults.keys.toggle_agent` from `ga` to `<leader>A` is left to follow-up ticket `JPR-4`.
- Adding a standalone `g`-prefixed shortcut to toggle the active comment destination (`github` vs `local` agent) is left to follow-up ticket `JPR-5`, and adding `h`/`<Left>` on file headers to collapse files in the full diff stream<sup>G8</sup> is left to follow-up ticket `JPR-8`.
- Automated enforcement covers `M.defaults.keys` and `plugin/ava-review.lua` (Tiers 1 and 2); read-only surface shortcuts (Tier 3) and modal chords (Tier 4) are governed by the mandatory rule in `AGENTS.md` rather than by inspecting live buffer keymaps at runtime.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. From the repository root, run the shortcut-conventions test directly in headless Neovim<sup>G9</sup> and confirm it prints `shortcut_conventions_spec: ok`.

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/shortcut_conventions_spec.lua
   ```

2. Run the full repository check (`cargo fmt --all --check`, `cargo clippy`, Rust workspace tests, and all Lua specs) and confirm every check passes.

   ```sh
   just check
   ```

3. Verify the test catches a disallowed default keybinding by temporarily changing `comment = "gc"` in `lua/ava-review/init.lua` to `comment = "<leader>c"` (or `comment = "c"`), re-running step 1 to confirm the spec exits non-zero naming `"comment"`, then restoring `lua/ava-review/init.lua`.

   ```sh
   git checkout -- lua/ava-review/init.lua
   ```

4. Read `## Keybinding / Shortcut Conventions` in `AGENTS.md` and `## Four-tier Neovim shortcut convention` in `docs/decisions.md` to confirm all four tiers, the follow-up ticket `JPR-4` transition note, and the compose float's<sup>G5</sup> `<M-s>` grandfathering note match project policy.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Agent Panel | A toggleable Neovim terminal split, float, or tab that hosts the interactive coding agent (Claude Code or Codex) during a pull-request review, hiding without quitting the agent process when closed. |
| **G2** Bracket-jump pair (bracket jumps) | Vim's two-key navigation convention pairing `]` (jump to next item) and `[` (jump to previous item), used by `ava-review.nvim` for `]t`/`[t` (next and previous review thread) and `]f`/`[f`, `]h`/`[h` (next and previous file or hunk in the full diff stream<sup>G8</sup>). |
| **G3** Cheatsheet | A centered, read-only floating window (opened with `:AvaReview keys` or `?` in read-only views) that lists every active `ava-review.nvim` shortcut using the user's configured keybindings. |
| **G4** Command Palette | The fuzzy-filter launcher (a floating window opened with bare `:AvaReview` or `<leader>J` in Neovim, or an interactive terminal menu from bare `ava-review`) that lists every command available in the current context by human-readable label and `[id]` with hover helper text. |
| **G5** Compose float | The floating Markdown editor window where a reviewer writes or edits a comment or reply. When composing a new comment on a linked GitHub pull request (outside unpushed local-only files), its `<C-g>` and `<M-s>` shortcuts choose whether the comment saves to GitHub or as a local coding-agent thread. |
| **G6** Control chord | A keyboard shortcut pressed by holding Control with another key (written `<C-*>` in Neovim notation, such as `<C-s>` or `<C-j>`), reserved for actions inside modals and editable text-input windows where plain letters insert text. |
| **G7** Floating thread popup | A read-only floating window opened on a commented line (default `gt`) that shows the full comment thread and binds single-key actions to reply, edit, delete, resolve, react, promote to GitHub, or send to the coding agent. |
| **G8** Full diff stream (diff stream) | A read-only buffer (or pair of scroll-bound buffers in split view) beside the PR sidebar panel<sup>G12</sup> that stacks every changed file in the pull request into one scrollable view with collapsible file folds. |
| **G9** Headless Neovim | Neovim launched without a terminal UI (`nvim --headless -u NONE -i NONE -l <file>`) so it executes Lua test scripts directly from the command line without loading any user configuration. |
| **G10** Non-changed worktree file | A file in the pull request's git worktree that was not modified by the pull request, opened inside a review tab. `lua/ava-review/keymaps.lua` attaches shortcuts (`gF`, `gp`, `gP`) to it that fire only when the current Neovim tab has an active review session and pass through otherwise. |
| **G11** PR conversation view | The read-only main-window buffer (`:AvaReview conversation`) that renders top-level pull-request comments as cards and binds single-key shortcuts to add, reply to, edit, delete, or react to comments. |
| **G12** PR sidebar panel | The read-only collapsible file tree beside the main review window that lists changed files, tracks viewed state (`v`), filters to unviewed files (`u`), and opens files, the diff summary, or the PR conversation view<sup>G11</sup>. |
| **G13** Review-wide session shortcut | One of the six session-level shortcuts (`gc`, `gp`, `gS`, `gs`, `ga`, `gP`, wired by `bind_session_keys` in `lua/ava-review/keymaps.lua`) that stay active across changed files, split-diff base buffers, the full diff stream<sup>G8</sup>, the PR sidebar panel<sup>G12</sup>, and the PR conversation view<sup>G11</sup> in an open review tab. |
| **G14** Submit preview | The read-only floating review-submission modal (`:AvaReview submit` or `gs`) that lists pending draft comments and any blocking issues, lets the reviewer pick Comment (`1`), Approve (`2`), or Request changes (`3`), and opens the summary editor (`e`). |
| **G15** Wizard stepper (wizard menus) | The interactive step-by-step prompt flow shown by `:AvaReview` and `ava-review` when a command is missing required options. Read-only choice steps are wizard menus navigated with bare single keys, while text-entry steps use standard modal keys (`<CR>`, `<Tab>`, `<S-Tab>`, and Normal-mode `q`/`<Esc>`, plus `<C-c>` to cancel in the CLI). |

</small>
