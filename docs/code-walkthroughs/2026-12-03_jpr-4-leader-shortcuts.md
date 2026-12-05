# Move the Default Command Palette and Agent Panel Shortcuts to `<leader>a` and `<leader>A`

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>13</td><td>Insertions (+)</td><td>157</td></tr>
> <tr><td>Added</td><td>0</td><td>Deletions (-)</td><td>67</td></tr>
> <tr><td>Deleted</td><td>0</td><td>Net change</td><td>+90</td></tr>
> </table>

</small>

## 1. Purpose

Opening `ava-review.nvim`'s Command Palette<sup>G2</sup> modal and Agent Panel<sup>G1</sup> used inconsistent default shortcuts: `<leader>J` required Shift+J to open the Command Palette, while `ga` placed the Agent Panel toggle under the editable-buffer `g`-prefix (shadowing Vim's native `ga` character-inspection command) instead of under `<leader>` where `ava-review.nvim` reserves defaults for top-level panel and modal openers. Sending review threads to a hidden floating agent<sup>G4</sup> window also showed a hardcoded `"press ga to open"` toast even when a reviewer had remapped or disabled the toggle shortcut.

This change:

- Moves the default global Command Palette<sup>G2</sup> shortcut from `<leader>J` to `<leader>a`, leaving `<leader>J` unbound by default.
- Moves the default Agent Panel<sup>G1</sup> toggle shortcut inside review sessions from `ga` to `<leader>A`, leaving `ga` unbound by default.
- Displays the configured Agent Panel<sup>G1</sup> toggle shortcut, or `:AvaReview agent` when disabled, in the toast after sending prompts to a hidden floating agent<sup>G4</sup>.
- Updates the Lua test helper so buffer-local `<leader>` keymap assertions work under any `mapleader`.
- Aligns the Lua shortcut specs and repository documentation with `<leader>a` and `<leader>A`.

## 2. Background technical context

```text
lua/ava-review/
├── keymaps.lua                 (changed)
├── agent/
│   ├── terminal.lua
│   └── window.lua
└── views/
    └── cheatsheet.lua
```

<small>

| Unit | What it is |
| --- | --- |
| `lua/ava-review/keymaps.lua` | Wires `ava-review.config.keys` to `<Plug>(ava-review-*)` globally (`bind_global_keys`), across review buffers<sup>G8</sup> (`bind_session_keys`), and with tab-guarded mappings<sup>G11</sup> (`bind_tab_aware_*`) when called by `lua/ava-review/init.lua`. |
| `lua/ava-review/agent/terminal.lua` | Manages the coding-agent `:terminal` process (keeping it alive when hidden) and binds `ava-review.config.keys.toggle_agent` in Normal mode on that buffer to hide the window. |
| `lua/ava-review/agent/window.lua` | Opens and styles coding-agent splits, tabs, and floats, reading `ava-review.config.keys.toggle_agent` dynamically to format the floating window footer. |
| `lua/ava-review/views/cheatsheet.lua` | Renders the `:AvaReview keys` floating modal from live `ava-review.config.keys` overrides on every open. |

</small>

## 3. Shape of the solution

This branch moves both `<leader>`-tier panel and modal defaults (the global Command Palette<sup>G2</sup> shortcut `<leader>a` and the review-session Agent Panel<sup>G1</sup> toggle `<leader>A`) across startup binding, default configuration, global-key cleanup, and the hidden floating agent<sup>G4</sup> toast, while keeping the `<Plug>(ava-review-palette)` and `<Plug>(ava-review-toggle-agent)` targets and `setup({ keys = ... })` remapping unchanged.

`plugin/ava-review.lua` binds `<leader>a` globally to `<Plug>(ava-review-palette)` at plugin load time only when `<leader>a` is currently unmapped, preserving any pre-existing user mapping. `lua/ava-review/init.lua` updates `M.defaults.keys.palette` to `"<leader>a"` and `M.defaults.keys.toggle_agent` to `"<leader>A"`. Because `plugin/ava-review.lua` creates the initial global mapping before a user calls `require("ava-review").setup(...)`, `lua/ava-review/keymaps.lua` tracks which global sequence the plugin owns in `bound_palette_key`:

**File: `lua/ava-review/keymaps.lua`**

```lua {1,6-10}
local bound_palette_key = "<leader>a"
...
function M.bind_global_keys(config)
    if type(bound_palette_key) == "string" and bound_palette_key ~= "" then
        local existing = vim.fn.maparg(bound_palette_key, "n", false, true)
        if existing and existing.rhs == "<Plug>(ava-review-palette)" then
            pcall(vim.keymap.del, "n", bound_palette_key)
        end
    end
    bound_palette_key = nil
    ...
end
```

Updating `bound_palette_key` alongside `plugin/ava-review.lua` ensures that calling `setup({ keys = { palette = false } })` or remapping `keys.palette` removes the initial `<leader>a` mapping without deleting a user-owned `<leader>a` whose target (`rhs`) is not `<Plug>(ava-review-palette)`. Without keeping `bound_palette_key` synchronized, disabling `keys.palette` would leave `<leader>a` mapped globally. `M.bind_global_keys` binds whatever non-empty `config.keys.palette` is configured when `setup(...)` runs, so users who want to keep their own `<leader>a` mapping pass `keys = { palette = false }` or a custom key to `setup(...)`.

For `toggle_agent`, `lua/ava-review/keymaps.lua` (`bind_session_keys`) already binds `config.keys.toggle_agent` in Normal mode (`nowait = true`, and `remap = true` so Neovim expands the `<Plug>` target) to `<Plug>(ava-review-toggle-agent)` across changed diff buffers, split base buffers<sup>G10</sup>, the diff stream<sup>G3</sup>, the PR sidebar panel<sup>G7</sup>, and the PR conversation view<sup>G6</sup>, while `lua/ava-review/agent/terminal.lua` (`bind_agent_buffer_keys`) binds `config.keys.toggle_agent` in Normal mode on the agent terminal<sup>G1</sup> buffer to hide the window without quitting the process. Global `<leader>a` and buffer-local `<leader>A` do not collide despite `nowait = true` on `<leader>A`, because Neovim keymaps are case-sensitive (`a` vs `A`) and `nowait` only skips waiting for longer sequences prefixed with `<leader>A`. `lua/ava-review/agent/window.lua` (which formats the floating agent<sup>G4</sup> window's footer hint) and `lua/ava-review/views/cheatsheet.lua` (`:AvaReview keys`) already read `config.keys` dynamically and immediately reflect `<leader>a` and `<leader>A`.

One consumer of the `toggle_agent` shortcut still hardcoded `ga`: `maybe_notify_background_float` in `lua/ava-review/agent/init.lua`, which shows a top-right info toast after `deliver_dispatch` sends prompts to a hidden floating agent<sup>G4</sup> (when `agent_direction = "float"`, background sends keep the float closed). It now delegates message formatting to an extracted pure helper:

**File: `lua/ava-review/agent/init.lua`**

```lua {1,4-6}
function M.build_background_float_notice_from_config(config, dispatch)
    local keys = type(config) == "table" and type(config.keys) == "table" and config.keys or {}
    local toggle_key = keys.toggle_agent
    local open_hint = (type(toggle_key) == "string" and toggle_key ~= "")
        and ("press %s to open"):format(toggle_key)
        or "run :AvaReview agent to open"
    ...
end
```

Extracting `build_background_float_notice_from_config(config, dispatch)` removes the hardcoded `ga`, reflects remapped or disabled `keys.toggle_agent` settings, and takes `dispatch` for the sent `threadIds` count.

In the Lua test suite, Neovim stores `<leader>A` in `nvim_buf_get_keymap` with `<leader>` already expanded (for example `\A` with the default `mapleader`, or `" A"` with a space `mapleader`), so direct string comparison against `"<leader>A"` fails. `tests/lua/support/helpers.lua` adds `find_buf_map(buf, mode, lhs)` (called by the boolean `has_buf_map` helper and `tests/lua/session_shortcuts_spec.lua`), querying `vim.fn.maparg(lhs, mode, false, true)` for key sequence `lhs` inside `vim.api.nvim_buf_call` and checking `mapping.buffer == 1` to confirm the match is buffer-local, so `<leader>` sequences resolve under any `mapleader` without falsely matching global maps. The existing `tests/lua/shortcut_conventions_spec.lua` file already allowlists `palette` and `toggle_agent` in `APPROVED_LEADER_KEYS` and verifies that `plugin/ava-review.lua` binds `ava-review.defaults.keys.palette` to `<Plug>(ava-review-palette)`.

Interface change:

Three Neovim text surfaces display the updated shortcuts: the `:AvaReview keys` cheatsheet, the floating agent<sup>G4</sup> window footer, and the toast shown after sending prompts to a hidden floating agent. Live terminal screenshots are blocked because no GUI terminal capture host is available in a headless session, so the wireframe below shows the changed text lines.

```text
1. :AvaReview keys cheatsheet (floating window)
+----------------------------------------------------------------------+
|                      Ava Review · Keyboard Shortcuts                        |
| Review Session & Agent                                               |
|   <leader>A           Toggle coding agent panel (hides without ...)  |
| ...                                                                  |
| Command Palette & Steppers                                           |
|   <leader>a           Open command palette (bare :AvaReview)               |
+----------------------------------------------------------------------+

2. Floating agent terminal window footer (agent_direction = "float")
+------------------ Ava Review · Claude -------------------+
| ...                                               |
+------ :q / <leader>A hide without quitting -------+

3. Toast after sending prompts to a hidden floating agent (top-right)
+---------------------------------------------------------------+
| sent 2 thread(s) to agent (press <leader>A to open)           |
+---------------------------------------------------------------+
(When keys.toggle_agent = false: "sent 2 thread(s) to agent (run :AvaReview agent to open)")
```

Decisions:

- **Bind the Agent Panel<sup>G1</sup> toggle shortcut (`<leader>A`) only inside active review buffers<sup>G8</sup> and Normal mode of the agent terminal, rather than globally across all Neovim buffers.** Global binding in `plugin/ava-review.lua` was rejected because `<Plug>(ava-review-toggle-agent)` requires an active review tab<sup>G9</sup> and would hijack `<leader>A` in unrelated editing buffers only to report an error.
- **Bind the Agent Panel<sup>G1</sup> toggle shortcut (`<leader>A`) only in Normal mode inside the agent terminal, rather than also in Terminal mode.** Terminal-mode binding was rejected because `<leader>` is typically `<Space>` or `\`, which would pause or intercept ordinary typing into Claude or Codex.
- **Build the toast shown after sending prompts to a hidden floating agent<sup>G4</sup> from the configured Agent Panel<sup>G1</sup> toggle shortcut (falling back to `:AvaReview agent` when disabled) instead of hardcoding `<leader>A`.** Hardcoding `<leader>A` was rejected because the floating agent window footer and `:AvaReview keys` cheatsheet already reflect user key overrides and disabled bindings.
- **Look up buffer-local keymaps in the Lua test helper with `vim.fn.maparg` (requiring the match to be buffer-local) instead of comparing raw key-sequence strings from `nvim_buf_get_keymap`.** Comparing `nvim_buf_get_keymap` `lhs` literals directly was rejected because Neovim expands `<leader>` in stored `lhs` strings (`\A` or `" A"`), causing false negatives unless `vim.fn.maparg` resolves `<leader>` and `mapping.buffer == 1` filters out global maps.

Not handled:

- Non-changed worktree files<sup>G5</sup> opened inside a review tab<sup>G9</sup> (where `lua/ava-review/views/diff/init.lua` calls `bind_tab_aware_*` from `lua/ava-review/keymaps.lua`) do not receive `<leader>A`, because buffer-local `expr` mappings stay attached if the same buffer is later viewed in a non-review tab, and returning an unexpanded `<leader>A` fallback does not safely replay user leader maps.
- Legacy `<leader>J` and `ga` defaults are removed without fallback aliases; users who prefer the previous keys can restore them via `setup({ keys = { palette = "<leader>J", toggle_agent = "ga" } })`.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Build the release engine binary (required before running `:AvaReview local`):

   ```sh
   cargo build --release -p ava-review
   ```

2. Launch Neovim inside a git checkout of this branch with no personal config shadowing `<leader>a`:

   ```sh
   nvim --clean --cmd "set rtp+=."
   ```

3. In Normal mode, press `<leader>a` (`\a` with the default `mapleader`, or `<Space>a` if Neovim was launched with `--cmd 'let mapleader=" "'` before `set rtp+=.`).
   - **Before this change:** `<leader>a` was unbound and `<leader>J` opened the Command Palette<sup>G2</sup>.
   - **Now:** `<leader>a` opens the Command Palette<sup>G2</sup> and `<leader>J` is unbound. Press `<Esc>` then `q` to close the palette.
4. Run `:AvaReview keys` and verify **Command Palette<sup>G2</sup> & Steppers** lists `<leader>a` and **Review Session & Agent** lists `<leader>A`, with neither `<leader>J` nor `ga` listed. Press `q` to close.
5. Start a local review session:

   > :AvaReview local

6. From the PR sidebar panel<sup>G7</sup>, diff stream<sup>G3</sup>, or a changed file buffer, press `<leader>A` to open the coding-agent terminal<sup>G1</sup> split. Enter Normal mode in the terminal (`<C-\><C-n>`), press `<leader>A` again, and confirm the agent window hides while the agent process stays alive.
7. Press `ga` in a review buffer<sup>G8</sup>:
   - **Before this change:** `ga` toggled the Agent Panel<sup>G1</sup> instead of running Vim's native character-code inspection.
   - **Now:** Vim performs its native character-code inspection instead of toggling the Agent Panel<sup>G1</sup>.
8. Disable both defaults and confirm the `<Plug>` targets stay available while `<leader>a` is removed:

   > :lua require("ava-review").setup({ keys = { palette = false, toggle_agent = false } })

   Confirm `:nmap <leader>a` reports no mapping while `:nmap <Plug>(ava-review-palette)` and `:nmap <Plug>(ava-review-toggle-agent)` remain defined.
9. Verify the floating agent<sup>G4</sup> window footer and hidden floating agent dispatch toast (default `<leader>A`, custom key, and disabled `:AvaReview agent` fallback) with the targeted headless Neovim specs, confirming they print `agent_terminal_spec: ok` and `agent_spec: ok`:

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/agent_terminal_spec.lua
   ```

   ```sh
   nvim --headless -u NONE -i NONE -l tests/lua/agent_spec.lua
   ```

10. Run the full workspace check (formatting, clippy, Rust tests, and all Lua specs, including `shortcut_conventions_spec.lua`):

    ```sh
    just check
    ```

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Agent Panel (agent terminal) | The per-review interactive Claude or Codex `:terminal` inside Neovim, displayed as a split, floating window, or dedicated tab (configured under `agent_direction` and toggled by `keys.toggle_agent`). Hiding its window keeps the agent process alive until the review session closes or the CLI exits. |
| **G2** Command Palette | The interactive fuzzy-filter modal opened by bare `:AvaReview` (or `keys.palette`) that lists every currently executable `ava-review.nvim` command with labels, hover helper text, and guided multi-step prompts. |
| **G3** Diff stream | The read-only Neovim buffer (`ava-review://stream/<n>`) that renders every changed file in a pull request as one scrollable diff view, where a reviewer can inspect hunks, mark files viewed, and press `<CR>` to open a real worktree file. |
| **G4** Floating agent | The Agent Panel<sup>G1</sup> layout (`agent_direction = "float"`) that displays Claude or Codex in a centered floating window. When a reviewer sends prompts without focusing it, the agent runs hidden in the background and shows a top-right info toast naming the shortcut (or `:AvaReview agent` when disabled) to open it. |
| **G5** Non-changed worktree file | A real file inside the pull request's git worktree that is not part of the PR diff, opened for reference inside a review tab<sup>G9</sup>. Unlike changed diff buffers, it receives only a few tab-guarded mappings<sup>G11</sup> so normal editing keys stay untouched in non-review tabs. |
| **G6** PR conversation view | The read-only Neovim buffer (`ava-review://conversation/<n>`) that displays top-level pull request comments and nested replies as cards, with bare single-key actions to comment, reply, edit, react, or send local threads to the coding agent. |
| **G7** PR sidebar panel | The collapsible file-tree sidebar shown beside the main review window, listing changed files with viewed progress, thread badges, an unviewed-only filter, and a link to the PR conversation view<sup>G6</sup>. |
| **G8** Review buffer | Any Neovim buffer participating in an active pull request review session, including changed file diffs, split base buffers<sup>G10</sup>, the diff stream<sup>G3</sup>, the PR sidebar panel<sup>G7</sup>, and the PR conversation view<sup>G6</sup>. |
| **G9** Review tab | The dedicated Neovim tabpage hosting one active `ava-review.nvim` review session (created by `:AvaReview open` or `:AvaReview local`). Shortcuts that require an active session check whether the current tabpage is a review tab. |
| **G10** Split base buffer | The read-only scratch buffer (`ava-review://base/...`) opened on the left side of a changed file in split diff mode to display the pull request's base-commit contents alongside the editable worktree file. |
| **G11** Tab-guarded mapping | A buffer-local Neovim `expr` keymap (`bind_tab_aware_*` in `lua/ava-review/keymaps.lua`) attached to a non-changed worktree file<sup>G5</sup> that runs a `ava-review.nvim` action inside a review tab<sup>G9</sup> and falls back to the original key sequence if the same buffer is viewed in a non-review tab. |

</small>
