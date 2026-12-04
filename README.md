# jpr-nvim

Review GitHub pull requests in Neovim. Run `:Jpr` to open the interactive
Command Palette or `:Jpr open` to pick an open pull request (or pass a PR
number or URL directly): `jpr-review` checks the pull request out into its own
worktree and opens a tab with a file tree of its changes and a stream of every
diff, kept in sync with GitHub. Every changed file opens as a diff, unified or
split.

The review engine (`jpr-review`) is a Rust workspace of frontend-neutral crates;
the Neovim plugin is a thin Lua frontend over its JSON-RPC protocol. See
[`docs/architecture.md`](docs/architecture.md) and
[`docs/protocol.md`](docs/protocol.md).

## Requirements

- A Rust toolchain ([rustup.rs](https://rustup.rs)) to build the engine.
- The GitHub CLI (`gh`). If `gh` is not logged in (or your token expires),
  `jpr-nvim` prompts you in Neovim with a button to run `gh auth login` and
  automatically resumes where you left off.
- git and Neovim 0.11 or newer.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "jpsyx/jpr-nvim",
  cmd = "Jpr",
  keys = {
    { "<leader>a", "<cmd>Jpr<cr>", desc = "Open Jpr command palette" },
  },
  opts = {
    -- Optional: a command that creates the worktree and prints its path (`{n}` is the PR number).
    -- worktree_cmd = "my-worktree-tool pr {n}",
    -- Optional: the diff view until you first run :Jpr toggle,
    -- "unified" (the default) or "split".
    -- view = "split",
    -- Optional: coding agent for :Jpr agent, :Jpr send, and :Jpr prepass:
    -- "claude" (the default) or "codex".
    -- agent = "claude",
    -- claude_cmd = "claude", -- executable, command string with flags, or argv list
    -- claude_model = nil, -- passed as --model when claude_cmd does not already set one
    -- claude_effort = nil, -- reasoning effort passed as --effort when claude_cmd does not already set one
    -- codex_cmd = "codex",
    -- agent_queue_messages = true, -- queue follow-ups by default (Ctrl+X Enter on Claude Code v2.1.247+, Codex -c composer keymap + Tab; false uses steering Enter; for manual Enter queueing in Claude Code, bind `"enter": "chat:queueSubmit"` in ~/.claude/keybindings.json)
    -- agent_direction = "vertical", -- "vertical" | "horizontal" | "float" | "tab"
    -- agent_width = nil, -- nil computes ~40% of columns; set a number to pin width
    -- agent_load_toggleterm = true, -- lazy-load toggleterm.nvim for TermOpen maps & shading
    -- Optional: override or disable (false) global (`palette`, `reset_layout`) and review-buffer keys.
    -- keys = {
    --   palette = "<leader>a",
    --   reset_layout = "<C-w>=",
    --   comment = "gc",
    --   suggest_comment = "gC",
    --   file_comment = "gf",
    --   pr_comment = "gp",
    --   comment_mode = "gm",
    --   full_diff = "gF",
    --   toggle_viewed = "gv",
    --   thread_popup = "gt",
    --   next_thread = "]t",
    --   prev_thread = "[t",
    --   send_agent = "gS",
    --   submit_review = "gs",
    --   toggle_agent = "<leader>A",
    --   toggle_panel = "gP",
    -- },
  },
}
```

`lazy.nvim` automatically detects the `"jpr"` module from `"jpsyx/jpr-nvim"`
when `opts` is passed and runs `build.lua` (`cargo build --release -p
jpr-review`) on install and `:Lazy update`, keeping the compiled engine binary
at `target/release/jpr-review` inside the plugin directory with no `~/.local/bin`
install step. `:Jpr open` checks both protocol and package versions during
startup and prompts you to run `:Lazy build jpr-nvim` if the plugin and binary
are out of sync.

Run `:checkhealth jpr` to verify Neovim `>= 0.11`, the bundled `jpr-review`
binary, `git`, `gh`, and `cargo`, or `:Lazy build jpr-nvim` to rebuild the
binary manually.

## Use

| Command | What it does |
| --- | --- |
| `:Jpr` (default key: `<leader>a`) | Open the interactive Command Palette with human-readable labels, hover helper text, and multi-step steppers for every command (`j`/`k` move, `l`/`<CR>` forward, `h`/`<S-Tab>` back, `<C-c>` immediate close in the palette, `q`/`<Esc>` cancel). When Neovim is opened outside a git repository, `:Jpr` first lets you pick an organization (if you belong to any) and a GitHub repository from your `gh` account, then opens the palette scoped to that repository (press `h` in the palette to switch repos); opening a PR clones the repo on demand into `$XDG_CACHE_HOME/jpr/repos/<owner>/<repo>` |
| `:Jpr open [n \| #n \| URL]` (shorthand: `:Jpr <n \| #n \| URL>`) | Omit the argument to open the interactive open-PR picker (backed by `jpr-review prs`; press `h` to step back and enter a PR number or URL manually), or pass a positive PR number, `#number`, or repository PR URL directly (including `:Jpr 123` as an alias for `:Jpr open 123`). Opens a review tab immediately with a live 4-stage loading view (worktree checkout stderr, engine startup, GitHub sync, and per-file diff percentage progress) until the stream renders |
| `:Jpr review [n \| #n \| URL]` | Alias for `:Jpr open`. Same arguments and the same picker. It is not a separate Command Palette entry |
| `:Jpr local [base]` (alias: `:Jpr self [base]`) | Review the current worktree in-place against its base branch (`develop` if present else `main`, or an explicit git ref such as `HEAD`). Bare `:Jpr local` (or `:Jpr self`) auto-attaches to an open PR on the current branch if one exists; passing an explicit `[base]` stays local-only. Edits stay unstaged in the current worktree and local threads dispatch in bulk via `:Jpr send` |
| `:Jpr keys` | Show the scrollable floating keyboard shortcuts cheatsheet (reflecting your `keys` config; also bound to `?` inside panel, stream, and PR conversation buffers) |
| `:Jpr sync` | Sync with GitHub now (it also syncs every minute in PR mode; in an unlinked local session, probes GitHub for an open PR on the branch and upgrades the live session in-place, pushing locally viewed files to GitHub) |
| `:Jpr push` | Push committed `HEAD` to the pull request's remote branch and resync (never auto-commits dirty files) |
| `:Jpr toggle [unified \| split]` | Flip every diff between unified and split, or jump directly to `unified` or `split`; the choice is remembered |
| `:Jpr panel` (default key: `gP`) | Toggle or reopen the left diff sidebar panel in the current review tab (preserving collapsed directories; sidebar, editor, and vertical AI panel widths automatically reconcile on window opens and closes) |
| `:Jpr reset-layout` (default key: `<C-w>=`) | Reset visible diff sidebar and coding-agent split dimensions to their configured sizes for the current layout (letting the vertical agent fill the editor slot when no editor is open) and equalize any middle editor splits; outside review tabs, `<C-w>=` runs native Neovim window equalization |
| `:Jpr pr-comment` (default key: `gp`) | Post a standalone pull request conversation comment, separate from the pending review. Works from the sidebar, diff summary, conversation, stream, and file buffers |
| `:Jpr stream` (alias: `:Jpr full`, default key: `gF`) | Return to the full branch diff view showing all changed files in a continuous scroll (shown in the Command Palette as `"Full Branch Diff"` whenever not already visible) |
| `:[range]Jpr comment [line \| file \| suggest]` | Open the compose float for a draft or local comment on the cursor line or visual range, or pass `line`, `file`, or `suggest` directly |
| `:Jpr comment-mode [github \| local]` (default key: `gm`) | Toggle the session's sticky default comment mode between `[github]` and `[local]` (or set `github` / `local` directly), updating the statusline, diff sidebar header pill, and any open toggleable compose float immediately (unlinked local sessions stay locked to `[local]`) |
| `:Jpr suggest` | Turn an uncommitted edit around the cursor into a GitHub draft suggestion and revert just that hunk |
| `:Jpr expand` | Toggle inline expansion of review thread messages across diff and stream buffers |
| `:Jpr conversation` | Open the top-level PR conversation view beside the panel |
| `:Jpr submit` (default key: `gs`) | Open the review submission preview modal (`COMMENT`, `APPROVE`, or `REQUEST_CHANGES`) with a confirmation prompt showing the action and draft count before publishing to GitHub |
| `:Jpr agent [claude \| codex]` (default key: `<leader>A`) | Toggle the coding-agent terminal without quitting it (`bufhidden = "hide"`, so `:q`, `<C-q>`, `<M-q>`, and `<leader>A` hide only the window while Claude keeps running; lazy-loads `toggleterm.nvim` when installed for `TermOpen` maps and shading), optionally selecting `claude` or `codex` directly |
| `:Jpr send` (default key: `gS`) | Preview the exact count of unsent local threads in a confirmation dialog, then auto-submit them to the coding agent (preserving focus in your review buffer) |
| `:Jpr prepass` | Dispatch a pre-pass review prompt asking the agent to write local findings via `jpr-review prepass-write` |
| `:Jpr close` | Stop the engine and close the tab |

The left sidebar panel acts as a vertical-only collapsible menu:

| Key | What it does |
| --- | --- |
| `j` / `k` | Move selection down / up across selectable rows |
| `h` / `<Left>` | Collapse directory or jump to its parent directory |
| `l` / `<Right>` | Expand a collapsed directory or step into its first child |
| `<CR>` / `o` | Open the PR conversation view or file from the worktree (`<CR>` also toggles directories) |
| `<C-t>` | Open the selected file, Diff summary, or PR conversation in a new duplicated review tab (including a fresh agent session if open) |
| `<C-v>` | Open the selected file, Diff summary, or PR conversation in a vertical split in the current editor |
| `<C-x>` | Open the selected file, Diff summary, or PR conversation in a horizontal split in the current editor |
| `r` | Rename or move the file or directory under the cursor (inline input + automatic LSP import updates) |
| `a` | Create a new file or directory (inline input; trailing `/` creates a directory + LSP `willCreateFiles`/`didCreateFiles`) |
| `v` | Toggle viewed for the file or directory (recursively across subdirectories) under the cursor |
| `u` | Show only files and directories that still need review (`UNVIEWED` or `DISMISSED`), or click the `filter: [u]` pill in the sidebar header. Press again to show the full tree. The filter is tab-specific (inherited on `:tabnew` / `<C-t>`, kept across `gP`, and not written to disk) |
| `?` | Show the keyboard shortcuts cheatsheet |

`j` and `k` highlight the row without a cursor block. The row background is
5% brighter in OKLab, and each colored piece of the line keeps its hue and
saturation while gaining 30% contrast (with a 4.5:1 WCAG AA readability floor)
against that background across dark and light colorschemes. A file or directory
name that does not fit stays on one line: the selected row continues past the
sidebar, or a small borderless tooltip shows the full path with matching
background and contrast when the screen cannot fit it. Moving off the row
restores the original colors and closes the tooltip.

Inline rename (`r`) and create (`a`) follow three path rules with live
destination hints: a plain name without `/` targets a sibling (or child of a
selected directory), a path containing `/` resolves relative to the project
root, and a `./` or `../` prefix resolves relative to the current directory.
Renames and creations run native Neovim LSP `workspace/willRenameFiles` /
`didRenameFiles` and `workspace/willCreateFiles` / `didCreateFiles` directly
with zero third-party plugin dependencies, updating imports and open buffers
automatically.

Newly created, renamed, or locally modified files that have not been pushed to
GitHub yet appear immediately in the sidebar with a `[local]` badge. You can
open their diffs, toggle local viewed state, and attach local agent threads
right away; GitHub comments and suggestions unlock once those files are pushed
via `:Jpr push`.

The top of the panel shows a reviewed-files progress bar (`█`/`░` with
`X/Y (Z%)`) above `Conversation`, a clickable `comments: [github] (gm)` /
`comments: [local] (gm)` comment-mode pill (showing `comments: [local]` in
unlinked local reviews) right above the clickable `filter: [u]` pill, and prefixes review counts with
`dirty · ↑N ↓M` when the worktree has uncommitted changes, `↑N ↓M` when ahead
or behind the pull request's remote head, or `[read-only]` after engine
recovery fallback. Changed file rows show `✎` (`JprModified`, linked to
`Special`) before locally modified files, `[local]` on local-only worktree
files, and suffix thread counts as `[G]` (GitHub), `[NL]` (local, e.g.
`[2L]`), or `[G · NL]` (both, e.g. `[2 · 1L]`).

In the stream:

| Key | What it does |
| --- | --- |
| `<CR>` | Open the file at that line |
| `h` / `<Left>` | Collapse an expanded file diff when on its file header line (normal left movement inside file contents; synchronized across split panes) |
| `l` / `<Right>` | Expand a collapsed file diff (synchronized across split panes; normal right movement on expanded lines) |
| `zo` / `zc` / `za` | Open / close / toggle a file diff fold (synchronized across split panes) |
| `v` | Toggle viewed and move to the next unviewed file |
| `]f` / `[f` | Next / previous file |
| `]h` / `[h` | Next / previous hunk |
| `?` | Show the keyboard shortcuts cheatsheet |

Viewed files start folded (`l`, `<Right>`, or `zo` expands one; `h` or `<Left>` on a file header, or `zc`, collapses any file with diff lines). `setup({ view = "split" })` picks
the view until you first toggle it.

In both changed diff buffers (and their base split buffers) and the stream:

| Key | `<Plug>` mapping | What it does |
| --- | --- | --- |
| `gc` (normal/visual) | `<Plug>(jpr-comment)` | New draft or local comment on the cursor line or visual range. When the view can take only one comment, `gc` opens that comment: a file comment on a sidebar file or a non-diff stream row, and a standalone PR comment in Diff summary, Conversation, or on those sidebar rows |
| `gC` (normal/visual) | `<Plug>(jpr-suggest-comment)` | New draft comment pre-filled with a `suggestion` block |
| `gf` | `<Plug>(jpr-file-comment)` | New file-level draft or local comment, including the file under the cursor in the sidebar |
| `gF` | `<Plug>(jpr-full-diff)` | Return to the full branch diff view |
| `gv` | `<Plug>(jpr-toggle-viewed)` | Toggle viewed for the current file (advancing to the next unviewed file when marking viewed) |
| `gt` | `<Plug>(jpr-thread-popup)` | Open the floating thread popup at the cursor |
| `]t` / `[t` | `<Plug>(jpr-next-thread)` / `<Plug>(jpr-prev-thread)` | Jump to the next / previous review thread |

Across all review buffers (diffs, base splits, stream, PR sidebar panel, and PR conversation):

| Key | `<Plug>` mapping | What it does |
| --- | --- | --- |
| `gp` | `<Plug>(jpr-pr-comment)` | New standalone PR conversation comment, separate from the pending review |
| `gm` | `<Plug>(jpr-comment-mode)` | Toggle the session's sticky default comment mode between `[github]` and `[local]` (updates statusline, sidebar pill, and future comment boxes) |
| `gP` | `<Plug>(jpr-toggle-panel)` | Toggle or reopen the diff sidebar panel |
| `<C-w>=` | `<Plug>(jpr-reset-layout)` | Reset sidebar and agent panel sizes for the visible layout and equalize editor splits (global Normal-mode key: passes through to native `<C-w>=` in tabs without a Jpr review) |
| `gS` | `<Plug>(jpr-send-agent)` | Confirm count and auto-submit unsent local threads to the coding agent (keeps focus in review buffer) |
| `gs` | `<Plug>(jpr-submit-review)` | Open the GitHub review submission modal (confirms action and draft count before publishing) |
| `<leader>A` | `<Plug>(jpr-toggle-agent)` | Toggle the coding-agent terminal window without stopping the running agent |

Set any entry in `setup({ keys = { ... } })` to `false` (or another key) to
disable or remap the default binding (including `panel_open_tab = "<C-t>"`,
`panel_open_vsplit = "<C-v>"`, and `panel_open_split = "<C-x>"` in the diff
sidebar) while keeping the `<Plug>(jpr-...)` mappings available.

Running `:tabnew` (or `:tabedit` / `:tab split`) from any panel inside an active
review duplicates that tab (diff sidebar, manual panel widths, `u` filter,
editor splits, and open agent panel) onto the same shared review engine. Each
duplicated tab starts its own fresh coding-agent session when the agent panel is
open, navigates files and panel widths independently, and stays live-synced on
viewed statuses, collapsed directories, and local/GitHub comments. `:Jpr close`
closes only the current tab; the engine shuts down when the last tab for that
review closes.

Inside the comment and review windows:

- **Thread popup (`gt`)**: `r` reply, `e` edit own comment, `d` delete own
  comment, `R` resolve/unresolve thread, `p` promote local thread to GitHub,
  `s` send local thread to agent, `+` toggle reaction, `X` retry failed
  message, `q` or `<Esc>` close.
- **Compose float**: titled with a `[github]` or `[local]` mode badge; `<C-s>`
  (normal/insert) save/submit to the active target (`github` or `local`),
  `<C-g>` (normal/insert) flip target between `[github]` and `[local]`
  (remembered per session), `<M-s>` (normal/insert) submit once to the
  alternate target, `<C-g>s` (insert) insert a `suggestion` fence pre-filled
  from the anchored lines, `<C-x><C-o>` (or `nvim-cmp` source `jpr_mentions`)
  for `@mention` completion, `q` or `<Esc>` (normal) cancel.
- **PR conversation (`:Jpr conversation`)**: `c` new PR comment, `r` reply to
  local PR thread, `e` edit own comment, `d` delete own comment, `p` promote
  local PR thread to GitHub, `s` send local PR thread to agent, `+` toggle
  reaction, `X` retry failed comment, `?` keyboard shortcuts, `q` close.
- **Submit modal (`:Jpr submit`)**: `1` Comment, `2` Approve, `3` Request
  changes, `e` edit review summary (`<C-s>` save, `q`/`<Esc>` cancel), `<CR>`
  jump to draft under cursor or submit, `<C-s>` submit review, `q` or `<Esc>`
  close.

Semantic highlight groups link to standard Neovim groups with `default = true`
so your colorscheme can override them (`JprThreadLocal` -> `DiagnosticHint`,
`JprModified` -> `Special`). Diff highlight groups (`JprDiffAdd`,
`JprDiffAddText`, `JprDiffDelete`, `JprDiffDeleteText`) compute soft
background-only tints blended from your colorscheme's `Normal` background
alongside curated 256-color `ctermbg` fallbacks and contrast-adjusted
`ctermfg` groups (refreshed automatically on `ColorScheme`, while preserving
explicit user overrides) so native Treesitter syntax highlighting and green/red
diff backgrounds remain legible in both truecolor and 256-color terminals (such
as Termius on iPad).

Restyle PR conversation comment cards through four source groups:
`JprCommentCard` (card background, linked to `NormalFloat`),
`JprCommentReplyCard` (linked to `JprCommentCard`), `JprCommentRail` (root rail
and rules, linked to `DiagnosticInfo`), and `JprCommentReplyRail` (reply rail,
rules, and `↳`, linked to `DiagnosticOk`). Card lines take only the card
group's background, so the header's author and date colors and Markdown colors
show through. The gutter groups `JprCommentGutter` and `JprCommentReplyGutter`
(rail foreground on card background) and the card line groups
`JprCommentCardLine` and `JprCommentReplyCardLine` (card background only) are
derived from them and recomputed on every `ColorScheme`, so they are not
user-overridable. Card text keeps `Normal`'s foreground on the card
background, so with a colorscheme whose float background contrasts poorly with
`Normal`'s text, override `JprCommentCard`. Reply cards nest by their rail, two
cells right of the root rail, while reply text starts at the same column as
root text. The card rail uses box-drawing characters and assumes
`ambiwidth=single`.

## Statusline

`require("jpr").statusline()` returns a compact summary of the current tab's
review session (`PR #42 · [github] · dirty ↑1 · 3/8 viewed · 2 drafts · 1 local`),
showing the active sticky comment mode (`[github]` or `[local]`), omitting inactive segments, and adding `[read-only]` or `sync!` when active. It
reads in-memory state in O(1) without loading session modules until a review is
opened and never spawns `git`, `gh`, or RPC calls.

With Neovim's built-in `statusline`:

```lua
vim.o.statusline = "%f %m %= %{v:lua.require('jpr').statusline()} %l:%c"
```

With [lualine.nvim](https://github.com/nvim-lualine/lualine.nvim):

```lua
require("lualine").setup({
  sections = {
    lualine_x = {
      function()
        return package.loaded["jpr"] and require("jpr").statusline() or ""
      end,
    },
  },
})
```

## Worktree sync and recovery

- **Remote head updates**: When a sync sees the pull request's remote `headSha`
  advance and the worktree is strictly behind, `jpr-review` stashes tracked and
  untracked edits, fast-forwards with `--ff-only --no-overwrite-ignore`, and
  re-applies the stash. Ahead, diverged, or mid-rebase/merge worktrees are left
  untouched so local history is never rewritten. If re-applying the stash hits
  conflicts, Neovim prompts between `Resolve myself` (opens the first conflicted
  file) and `Ask agent to resolve` (dispatches a conflict round to `:Jpr agent`
  while keeping the stash entry intact until clean).
- **Crash recovery**: If `jpr-review serve` exits unexpectedly mid-review, the
  plugin logs the exit code and stderr tail to
  `stdpath("state")/jpr/engine-pr-<n>.log` (`0600`) and restarts the engine once
  automatically. A second crash switches the tab into `[read-only]` mode while
  preserving open buffers and unsaved compose drafts.

## CLI

Running `jpr-review` with no subcommand on an interactive terminal opens the
CLI Command Palette on stderr with human-readable labels, hover helper text,
and discriminant-first steppers for every subcommand (without a TTY, bare
`jpr-review` prints help to stderr and exits non-zero without blocking). Every
subcommand and option also has full flag parity for scripts, CI, and agents:

```sh
jpr-review                                         # interactive Command Palette (TTY)
jpr-review owners                                  # list viewer and GitHub orgs as JSON
jpr-review repos [--owner login] [--limit 100]     # list GitHub repositories as JSON
jpr-review prs [--repo owner/name] [--limit 50]    # list open pull requests as JSON
jpr-review checkout --pr 42 [--repo owner/name]    # check out PR #42 (auto-clones when outside a repo)
jpr-review state-path --pr 42 --repo owner/name    # print PR state directory
```

## Agent CLI

The coding agent running inside `:Jpr agent` receives `JPR_SOCKET` and `JPR_PR`
in its environment, with `<plugin_root>/target/release` prepended to `PATH`, and
drives local review threads through `jpr-review`:

```sh
jpr-review guide                                   # print agent workflow & rules
jpr-review threads --local                         # list local threads as JSON
jpr-review reply <thread-id> --body "..."          # answer a local thread
jpr-review prepass-write --input findings.json     # write answered pre-pass threads
```

All three thread commands talk to the running `jpr-review serve` Unix domain
socket first so Neovim redraws immediately; when no daemon is running, `threads`
falls back to reading the on-disk store while `reply` and `prepass-write`
mutate `local.json` under `local.lock`.

## Develop

```sh
just check        # fmt, clippy, Rust tests, Lua specs
just test         # Rust tests only
just test-lua     # Lua specs only
just run --help   # the engine's commands
```

## Agent skills

Agent skills are not tracked in git, but `skills-lock.json` is.
`just skills-install` restores them after a clone.
