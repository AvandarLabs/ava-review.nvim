# Rename to Ava Review (`ava-review.nvim`) and Scrub Private Dotfiles References

<small>

> <table border="0">
> <tr><th colspan="2">Files</th><th colspan="2">Lines</th></tr>
> <tr><td>Changed (total)</td><td>292</td><td>Insertions (+)</td><td>3,401</td></tr>
> <tr><td>Added</td><td>1</td><td>Deletions (-)</td><td>3,294</td></tr>
> <tr><td>Deleted</td><td>1</td><td>Net change</td><td>+107</td></tr>
> </table>

</small>

## 1. Purpose

The Neovim plugin and its Rust review engine<sup>G12</sup> were still published under personal repository ownership, exposed previous `jpr` names across Neovim commands, highlight groups<sup>G9</sup>, the CLI binary, and its environment variables, and carried historical design plans detailing private workstation dotfiles and sync commands. Preparing the repository for public release under the `AvandarLabs` GitHub organization required a single consistent product name ("Ava Review", short name "AvaRev") and removal of all references to private workstation dotfiles.

This change:

- Renames the repository, CLI, plugin, highlight groups<sup>G9</sup>, and environment variables to `ava-review.nvim` and `ava-review`, bumping the review engine<sup>G12</sup> and plugin versions together to `0.9.0`.
- Registers `:AvaReview` and a short `:AvaRev` alias with identical subcommands and command-line completion, including after Neovim line ranges.
- Rebrands user-visible Neovim modals, toasts<sup>G15</sup>, keymap descriptions, health checks, and CLI help text as **Ava Review**.
- Removes private workstation dotfiles steps from project documentation while keeping contributor attribution and the shared agent skill<sup>G1</sup> lockfile intact.

## 2. Background technical context

```text
build.lua                        (changed)
skills-lock.json
crates/
├── ava-review/                  (changed)
└── review-rpc/src/protocol.rs
plugin/ava-review.lua            (changed)
lua/ava-review/
├── init.lua                     (changed)
├── commands/dispatch.lua        (changed)
└── session/engine.lua           (changed)
docs/
├── product-manager/
└── rules/rust.md
```

<small>

| Unit | What it is |
| --- | --- |
| `build.lua` | Plugin build hook that `lazy.nvim` runs on install, `:Lazy update`, and `:Lazy build ava-review.nvim`. It calls `lua/ava-review/build.lua` to compile the bundled `ava-review` release binary under `target/release/`. |
| `skills-lock.json` | Lockfile pinning the repository's installed agent skills<sup>G1</sup>, including the `repo-product-manager` product board<sup>G11</sup> skill. Running `just skills-install` restores those skills into gitignored local skill directories. |
| `crates/ava-review/` | Rust binary crate (moved from `crates/jpr-review/`) wiring the frontend-neutral `crates/review-*` engine crates<sup>G6</sup> into the `ava-review` CLI and `ava-review serve` daemon. It passes `STATE_APP` (`"ava-review"`) to `review-store-fs` and `review-workspace-git` for `$XDG_STATE_HOME` review state<sup>G14</sup> and `$XDG_CACHE_HOME` managed clone<sup>G10</sup> paths. |
| `review-rpc/src/protocol.rs` | Defines `PROTOCOL_VERSION = 14` and the newline-delimited JSON-RPC 2.0 wire envelope that `ava-review serve` exchanges with `lua/ava-review/rpc.lua`. |
| `plugin/ava-review.lua` | Neovim startup script (moved from `plugin/jpr.lua`) registering `:AvaReview`, `:AvaRev`, `<Plug>(ava-review-*)` mappings, and default `<leader>a` and `<C-w>=` shortcuts. It lazily delegates Ex commands<sup>G7</sup>, command-line completion, and `<Plug>` actions into `lua/ava-review/init.lua` on first use. |
| `lua/ava-review/init.lua` | Entry module loaded by `require("ava-review")` when `lazy.nvim` auto-detects `lua/ava-review/` or `plugin/ava-review.lua` runs a command. It stores `M.VERSION` (`"0.9.0"`), configuration defaults, and the top-level command and completion entry points. |
| `commands/dispatch.lua` | Parses `:AvaReview` and `:AvaRev` command lines and dispatches subcommands and `<Plug>` actions into `lua/ava-review/session/`. It also completes the 21 subcommands and their arguments using `lua/ava-review/commands/schema/`. |
| `session/engine.lua` | Spawns `ava-review serve` via `lua/ava-review/rpc.lua` and runs the startup `initialize` handshake<sup>G8</sup> for each review session<sup>G13</sup>. It rejects stale engine binaries whose `protocolVersion` or `version` disagrees with `PROTOCOL_VERSION` (`14`) or `M.VERSION` (`"0.9.0"`), directing the user to `:Lazy build ava-review.nvim`. |
| `docs/product-manager/` | In-repo markdown product board<sup>G11</sup> managed by the `repo-product-manager` agent skill<sup>G1</sup>. It stores tracked tasks (`JPR-1` through `JPR-10`) under `tasks/` and `archive/` alongside contributor records in `team.md`. |
| `docs/rules/rust.md` | Repository Rust coding and versioning rules. It designates root `Cargo.toml` as the single workspace version source and requires a version bump per committed change, with a pre-1.0 minor bump for user-visible additions. |

</small>

## 3. Shape of the solution

This branch combines two independent changes: renaming every user-facing and frontend identifier across the Rust CLI binary and Neovim plugin from `jpr` to `ava-review` while advancing both the Cargo workspace and Neovim plugin versions together to `0.9.0`, and removing private workstation dotfiles steps from historical project documentation. The frontend-neutral engine crate<sup>G6</sup> (`crates/review-*`) names, architecture, and JSON-RPC wire contract (`PROTOCOL_VERSION = 14`) stay unchanged; only their embedded agent prompts, error messages, socket thread names, auto-stash metadata, and tests adopt the new names.

In Rust, `crates/jpr-review/` moves to `crates/ava-review/` and sets `STATE_APP` to `"ava-review"`, which moves review state<sup>G14</sup> directories under `$XDG_STATE_HOME` and managed clone<sup>G10</sup> paths under `$XDG_CACHE_HOME` from `jpr` to `ava-review`. The CLI environment variables rename from `JPR_*` to `AVA_REVIEW_SOCKET` (daemon socket path), `AVA_REVIEW_PR` (default PR number), and `AVA_REVIEW_WORKTREE_CMD` (custom worktree command). In Neovim, `plugin/jpr.lua` moves to `plugin/ava-review.lua` and `lua/jpr/` moves to `lua/ava-review/`, replacing the `jpr` prefix across `<Plug>(ava-review-*)` mappings, `AvaReview*` highlight groups<sup>G9</sup>, `ava-review://` buffer URIs<sup>G3</sup>, `ava-review-*` filetypes and namespaces, the `ava_review_mentions` `nvim-cmp` `@mention` completion source, the `stdpath("state")/ava-review/` path used for engine crash logs and unified/split view-mode persistence<sup>G16</sup>, and `:checkhealth ava-review`. Because `lazy.nvim`'s module resolver normalizes both the repository name (`"ava-review.nvim"`) and the directory name (`"ava-review"`) to `"avareview"`, `lazy.nvim` auto-detects `lua/ava-review/` when a user installs `"AvandarLabs/ava-review.nvim"` with `opts`, without an explicit `main` override.

Beyond renaming symbols, `plugin/ava-review.lua` registers both `:AvaReview` and its short alias `:AvaRev` with `range = true` against the same command handler and completion callback. Because Neovim passes the full command line including any leading line range (such as `'<,'>AvaRev toggle `, without the leading `:`) to the completion callback, `M.complete` calls `slice_from_command` first to strip everything before the command token so word 1 is the command, word 2 is the subcommand, and word 3 is its argument.

**File: `lua/ava-review/commands/dispatch.lua`**

```lua {3-8}
local function slice_from_command(cmdline)
    local raw = cmdline or ""
    local full_index = raw:find("%f[%a]AvaReview%f[%A]")
    local alias_index = raw:find("%f[%a]AvaRev%f[%A]")
    local start_index = full_index
    if alias_index and (not start_index or alias_index < start_index) then
        start_index = alias_index
    end
    if start_index then
        return raw:sub(start_index)
    end
    return raw
end
```

On the highlighted lines, `slice_from_command` locates both `AvaReview` and `AvaRev` bounded by non-alphabetic characters (`%f[%a]`/`%f[%A]`) and picks whichever index comes first before `raw:sub(start_index)` slices the command tail. If it checked for `AvaReview` first and only fell back to `AvaRev`, typing `:AvaRev open https://github.com/octo/AvaReview/pull/12 ` would match `AvaReview` between the URL slashes and slice to `"AvaReview/pull/12 "`, which `M.complete` sees as one word plus a trailing space (token 2, subcommand position) and fills with all 21 subcommands instead of returning `{}` (no completions past the argument). Taking the earlier index ensures the leading command token is matched first whether a numeric or mark line range precedes it or a later argument contains the other command name.

Interface change: live captures are blocked because Ava Review is a terminal and Neovim plugin with no GUI terminal capture harness in this headless environment. User-visible floating window titles, toast<sup>G15</sup> headers, the auth notice<sup>G2</sup> modal, cheatsheet<sup>G4</sup> entries, and the CLI palette<sup>G5</sup> header now display **Ava Review** branding, and missing- or stale-binary error messages direct the user to `:Lazy build ava-review.nvim`:

```text
[1] Neovim Command Palette                   [2] Error Toast
┌─────────── Ava Review Commands ──────────┐ ┌──── Ava Review · Error ─────┐
│ > Type to filter commands...             │ │ ava-review binary not found │
├──────────────────────────────────────────┤ │ at <path>; run :Lazy build  │
│ ▸ Open Pull Request  [open]              │ │ ava-review.nvim             │
│     Pick an open pull request or enter a │ └─────────────────────────────┘
│     PR number or URL to start reviewing. │
└──────────────────────────────────────────┘

[3] Keyboard Shortcuts Cheatsheet
┌──────── Ava Review · Keyboard Shortcuts ────────┐
│  Command Palette & Steppers                     │
│    <leader>a              Open command palette  │
│                           (bare :AvaReview /    │
│                            :AvaRev)             │
│    :AvaReview / :AvaRev   Open command palette  │
│    :AvaReview keys        Show keyboard         │
│                           shortcuts             │
└─────────────────────────────────────────────────┘

Key: [1] Neovim Command Palette (:AvaReview / :AvaRev);
     [2] error toast;
     [3] keyboard shortcuts cheatsheet (:AvaReview keys).
```

```text
[4] Auth Notice Modal                  [5] CLI Palette (TTY)
┌── GitHub Authentication Required ──┐ Ava Review Commands
│ Ava Review cannot work without an  │ > Type to filter commands...
│ authenticated GitHub CLI (gh).     │
│                                    │ ▸ List Open Pull Requests  [prs]
│ ▸ Authenticate with GitHub  [auth] │     Lists open pull requests in a
│   Cancel  [cancel]                 │     repository as a JSON array.
└────────────────────────────────────┘ [type] filter  [Enter] select

Key: [4] auth notice modal;
     [5] borderless CLI palette rendered by bare ava-review on a TTY.
```

Decisions:

- **Adopt `AvandarLabs/ava-review.nvim`, `lua/ava-review/`, `:AvaReview`/`:AvaRev`, and `ava-review` together in one release instead of keeping `lua/jpr` or `:Jpr` behind the new repository name.** Matching `lua/ava-review/` to the `.nvim` repository slug lets `lazy.nvim` auto-detect the Lua module without an explicit `main` option in user plugin specs, and avoids shipping mixed `Ava Review` and `jpr` names before 1.0.
- **Keep the `repo-product-manager` skill in `skills-lock.json` and contributor records in `docs/product-manager/` while removing personal repository ownership and private workstation dotfiles steps from historical documentation.** Removing the product board<sup>G11</sup> or skill lockfile would discard shared workflows and contributor history, whereas leaving workstation-specific paths and dotfiles sync scripts in plan documents would expose host-specific setup in a public repository.
- **Bump the Cargo workspace and Neovim plugin versions from `0.8.0` to `0.9.0` while leaving the JSON-RPC `PROTOCOL_VERSION` at `14`.** Keeping `0.8.0` would violate `docs/rules/rust.md` (which requires a version bump for every committed change and a pre-1.0 minor bump for user-visible additions) and let the Neovim plugin accept stale `0.8.0` engine binaries during the startup `initialize` handshake<sup>G8</sup>, whereas bumping `PROTOCOL_VERSION` to `15` is unnecessary because the wire methods and payload schemas did not change.

Not handled:

- Neither automatic migration of pre-rename directories (`$XDG_STATE_HOME/jpr`, `$XDG_CACHE_HOME/jpr`, and Neovim `stdpath("state")/jpr/`) nor compatibility shims for `:Jpr`, `require("jpr")`, `Jpr*` highlight groups<sup>G9</sup>, or `<Plug>(jpr-*)` mappings are included in this pre-1.0 rename.
- Transferring and renaming the remote GitHub repository (`origin`) and updating local Neovim plugin specs are external operations outside this branch.
- Historical ticket identifiers (`JPR-1` through `JPR-10`) and archived branch-merge notes inside `docs/product-manager/` remain unchanged to preserve existing issue references.

<div style="page-break-before: always"></div>

## Appendix A. Manual testing

<small>

1. Build the renamed Rust engine binary<sup>G12</sup> and verify its version and help description:

   ```sh
   cargo build --release -p ava-review
   ```

   ```sh
   ./target/release/ava-review --version
   ```

   ```sh
   ./target/release/ava-review --help
   ```

   Confirm `--version` prints `ava-review 0.9.0` and `--help` describes the review engine<sup>G12</sup> behind Ava Review (`ava-review.nvim`).

2. Run the full formatting, clippy, Rust test, and headless Neovim Lua test suite:

   ```sh
   just check
   ```

   Confirm every Rust crate test and all 65 Lua specs pass with zero clippy warnings.

3. Launch Neovim from the repository root with this checkout on `runtimepath` (for example, `nvim --clean --cmd "set rtp+=."`) and verify `:checkhealth`:

   ```vim
   :checkhealth ava-review
   ```

   Confirm the `ava-review` section reports `OK` for Neovim `>= 0.11`, bundled `ava-review 0.9.0`, `git`, `gh`, and `cargo`.

4. Verify both user commands, completion, and rebranded modals inside Neovim:
   - Run `:AvaReview` and confirm the Command Palette<sup>G5</sup> title reads **Ava Review Commands**.
   - Close it with `<C-c>`, run `:AvaRev`, and confirm the same Command Palette<sup>G5</sup> opens.
   - Type `:AvaRev toggle ` and press `<Tab>` to confirm `unified` and `split` complete.
   - Type `:AvaRev open https://github.com/octo/AvaReview/pull/12 ` and press `<Tab>` to confirm no subcommand list appears.
   - Run `:AvaRev keys` and confirm the cheatsheet<sup>G4</sup> title reads **Ava Review · Keyboard Shortcuts** and lists `:AvaReview / :AvaRev`.

5. Confirm zero hardcoded personal home paths remain in project documentation and zero old `jpr` identifiers remain in runtime code or top-level documentation:

   ```sh
   git grep -in -E '/Users/|/home/' -- README.md AGENTS.md docs/superpowers/ docs/architecture.md docs/decisions.md docs/protocol.md docs/rules/
   ```

   ```sh
   git grep -n -E '\b(jpr-review|jpr-nvim|Jpr)\b' -- Cargo.toml build.lua justfile plugin/ lua/ crates/ README.md AGENTS.md
   ```

   Confirm both commands print no matches.

</small>

<div style="page-break-before: always"></div>

## Appendix B. Glossary

<small>

| Term | Meaning |
| --- | --- |
| **G1** Agent skill | A reusable instruction package for coding agents working in this repository, pinned in `skills-lock.json` and restored into gitignored local directories by `just skills-install`. |
| **G2** Auth notice | The centered floating Neovim modal titled "GitHub Authentication Required" that opens when the GitHub CLI (`gh`) is not signed in, letting the reviewer run `gh auth login` in place and resume. |
| **G3** Buffer URI | A virtual Neovim buffer name starting with `ava-review://` for plugin-managed read-only views such as the diff sidebar, full diff stream, base-revision diff pane, loading screen, and PR conversation. |
| **G4** Cheatsheet | The scrollable floating modal opened by `:AvaReview keys` or `?` that lists active Ava Review commands and keyboard shortcuts. |
| **G5** Command Palette (CLI palette) | The interactive, type-to-filter command picker titled "Ava Review Commands" that opens when running bare `:AvaReview` or `:AvaRev` (or `<leader>a`) in Neovim, or bare `ava-review` in an interactive terminal. |
| **G6** Engine crate | One of the shared, UI-free Rust crates under `crates/review-*` that implement pull-request review rules, GitHub access, file-backed storage, and Git operations independently of Neovim or any terminal UI. |
| **G7** Ex command | A colon-prefixed Neovim command typed on the command line, such as `:AvaReview` or its short alias `:AvaRev`. |
| **G8** Handshake | The startup `initialize` JSON-RPC exchange run when a review session<sup>G13</sup> starts; it checks that the `protocolVersion` and release `version` returned by the engine binary<sup>G12</sup> match the plugin's constants and rejects stale binaries. |
| **G9** Highlight group | A named Neovim color and text-style rule (prefixed `AvaReview*` after this rename, formerly `Jpr*`) used to style diffs, thread markers, modals, and toasts<sup>G15</sup>. |
| **G10** Managed clone | A cached Git clone maintained by the review engine<sup>G12</sup> under `$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>` so a reviewer can open and check out a pull request when Neovim was started outside a local checkout. |
| **G11** Product board | The in-repo markdown task and contributor directory under `docs/product-manager/`, managed by the `repo-product-manager` agent skill<sup>G1</sup> to track work items (`JPR-1` through `JPR-10`) without an external issue tracker. |
| **G12** Review engine (engine binary) | The compiled Rust executable (`ava-review`) bundled under `target/release/` that runs standalone CLI commands and the `ava-review serve` background daemon behind Neovim review sessions<sup>G13</sup>. |
| **G13** Review session | An active pull-request or local-worktree review open in Neovim, backed by a running `ava-review serve` process over JSON-RPC. |
| **G14** Review state | The per-pull-request or per-branch JSON state files (`session.json`, `viewed.json`, `github.json`, `local.json`, and `rounds.jsonl`) stored by the review engine<sup>G12</sup> under `$XDG_STATE_HOME/ava-review/`. |
| **G15** Toast | A small floating notification window in Neovim (such as `Ava Review · Error` or `Ava Review · Working`) that reports progress, status updates, warnings, and errors; non-progress toasts auto-dismiss after a timeout. |
| **G16** View-mode persistence | Saving the reviewer's chosen diff layout (`unified` or `split`, toggled with `:AvaReview toggle`) in `stdpath("state")/ava-review/view-mode` so Neovim restores it across restarts. |

</small>
