# Ava Review (`ava-review.nvim`)

Review GitHub pull requests in Neovim with **Ava Review** (**AvaRev** for short),
an open-source plugin maintained by AvandarLabs. Run `:AvaReview` (or its
shorthand alias `:AvaRev`) to open the interactive Command Palette, or
`:AvaReview open` to pick an open pull request (or pass a PR number or URL
directly): `ava-review` checks the pull request out into its own worktree and
opens a tab with a file tree of its changes and a stream of every diff, kept in
sync with GitHub. Every changed file opens as a diff, unified or split.

The review engine (`ava-review`) is a Rust workspace of frontend-neutral crates;
the Neovim plugin is a thin Lua frontend over its JSON-RPC protocol. See
[`docs/architecture.md`](docs/architecture.md) and
[`docs/protocol.md`](docs/protocol.md).

## Requirements

- A Rust toolchain ([rustup.rs](https://rustup.rs)) to build the engine.
- The GitHub CLI (`gh`). If `gh` is not logged in (or your token expires),
  Ava Review prompts you in Neovim with a button to run `gh auth login` and
  automatically resumes where you left off.
- git and Neovim 0.11 or newer.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "AvandarLabs/ava-review.nvim",
  cmd = { "AvaReview", "AvaRev" },
  keys = {
    { "<leader>a", "<cmd>AvaReview<cr>", desc = "Open Ava Review command palette" },
    { "<leader>A", "<Plug>(ava-review-toggle-agent)", mode = { "n", "x" }, desc = "Toggle coding agent or insert visual code reference" },
  },
  opts = {
    -- Optional: a command that creates the worktree and prints its path (`{n}` is the PR number).
    -- worktree_cmd = "my-worktree-tool pr {n}",
    -- Optional: the diff view until you first run :AvaReview toggle,
    -- "unified" (the default) or "split".
    -- view = "split",
    -- Optional: coding agent for :AvaReview agent, :AvaReview send, and :AvaReview prepass:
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
    -- Optional: override or disable (false) global (`palette`, `toggle_agent`, `reset_layout`) and review-buffer keys.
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

`lazy.nvim` automatically detects the `"ava-review"` module from `"AvandarLabs/ava-review.nvim"`
when `opts` is passed and runs `build.lua` (`cargo build --release -p
ava-review`) on install and `:Lazy update`, keeping the compiled engine binary
at `target/release/ava-review` inside the plugin directory with no `~/.local/bin`
install step. `:AvaReview open` checks both protocol and package versions during
startup and prompts you to run `:Lazy build ava-review.nvim` if the plugin and binary
are out of sync.

Run `:checkhealth ava-review` to verify Neovim `>= 0.11`, the bundled `ava-review`
binary, `git`, `gh`, and `cargo`, or `:Lazy build ava-review.nvim` to rebuild the
binary manually.

## Use

| Command | What it does |
| --- | --- |
| `:AvaReview` (alias: `:AvaRev`, default key: `<leader>a`) | Open the interactive Command Palette with human-readable labels, hover helper text, and multi-step steppers for every command (`j`/`k` move, `l`/`<CR>` forward, `h`/`<S-Tab>` back, `<C-c>` immediate close in the palette, `q`/`<Esc>` cancel). When Neovim is opened outside a git repository, `:AvaReview` first lets you pick an organization (if you belong to any) and a GitHub repository from your `gh` account, then opens the palette scoped to that repository (press `h` in the palette to switch repos); opening a PR clones the repo on demand into `$XDG_CACHE_HOME/ava-review/repos/<owner>/<repo>` |
| `:AvaReview open [n \| #n \| URL]` (shorthand: `:AvaReview <n \| #n \| URL>`) | Omit the argument to open the interactive open-PR picker (backed by `ava-review prs`; press `h` to step back and enter a PR number or URL manually), or pass a positive PR number, `#number`, or repository PR URL directly (including `:AvaReview 123` as an alias for `:AvaReview open 123`). Opens a review tab immediately with a live 4-stage loading view (worktree checkout stderr, engine startup, GitHub sync, and per-file diff percentage progress) until the stream renders |
| `:AvaReview review [n \| #n \| URL]` | Alias for `:AvaReview open`. Same arguments and the same picker. It is not a separate Command Palette entry |
| `:AvaReview local [base]` (alias: `:AvaReview self [base]`) | Review the current worktree in-place against its base branch (`develop` if present else `main`, or an explicit git ref such as `HEAD`). Bare `:AvaReview local` (or `:AvaReview self`) auto-attaches to an open PR on the current branch if one exists; passing an explicit `[base]` stays local-only. Edits stay unstaged in the current worktree and local threads dispatch in bulk via `:AvaReview send` |
| `:AvaReview keys` | Show the scrollable floating keyboard shortcuts cheatsheet (reflecting your `keys` config; also bound to `?` inside panel, stream, and PR conversation buffers) |
| `:AvaReview sync` | Sync with GitHub now (it also syncs every minute in PR mode; in an unlinked local session, probes GitHub for an open PR on the branch and upgrades the live session in-place, pushing locally viewed files to GitHub) |
| `:AvaReview push` | Push committed `HEAD` to the pull request's remote branch and resync (never auto-commits dirty files) |
| `:AvaReview toggle [unified \| split]` | Flip every diff between unified and split, or jump directly to `unified` or `split`; the choice is remembered |
| `:AvaReview panel` (default key: `gP`) | Toggle or reopen the left diff sidebar panel in the current review tab (preserving collapsed directories; sidebar, editor, and vertical AI panel widths automatically reconcile on window opens and closes) |
| `:AvaReview reset-layout` (default key: `<C-w>=`) | Reset visible diff sidebar and coding-agent split dimensions to their configured sizes for the current layout (letting the vertical agent fill the editor slot when no editor is open) and equalize any middle editor splits; outside review tabs, `<C-w>=` runs native Neovim window equalization |
| `:AvaReview pr-comment` (default key: `gp`) | Post a standalone pull request conversation comment, separate from the pending review. Works from the sidebar, diff summary, conversation, stream, and file buffers |
| `:AvaReview stream` (alias: `:AvaReview full`, default key: `gF`) | Return to the full branch diff view showing all changed files in a continuous scroll (shown in the Command Palette as `"Full Branch Diff"` whenever not already visible) |
| `:[range]AvaReview comment [line \| file \| suggest]` | Open the compose float for a draft or local comment on the cursor line or visual range, or pass `line`, `file`, or `suggest` directly |
| `:AvaReview comment-mode [github \| local]` (default key: `gm`) | Toggle the session's sticky default comment mode between `[github]` and `[local]` (or set `github` / `local` directly), updating the statusline, diff sidebar header pill, and any open toggleable compose float immediately (unlinked local sessions stay locked to `[local]`) |
| `:AvaReview suggest` | Turn an uncommitted edit around the cursor into a GitHub draft suggestion and revert just that hunk |
| `:AvaReview expand` | Toggle inline expansion of review thread messages across diff and stream buffers |
| `:AvaReview conversation` | Open the top-level PR conversation view beside the panel |
| `:AvaReview diff-guide` | Open the grouped Diff Guide with live viewed progress and open thread badges |
| `:AvaReview guide-markdown` | Read the rendered guide Markdown |
| `:AvaReview prep-summary` | Read the prepared review summary |
| `:AvaReview test-plan` | Read the prepared manual test plan |
| `:AvaReview walkthrough` | Read the walkthrough Markdown |
| `:AvaReview walkthrough-pdf` | Open this comparison's walkthrough PDF in the system viewer |
| `:AvaReview submit` (default key: `gs`) | Open the review submission preview modal (`COMMENT`, `APPROVE`, or `REQUEST_CHANGES`) with a confirmation prompt showing the action and draft count before publishing to GitHub |
| `:[range]AvaReview agent [claude \| codex]` (default key: `<leader>A` in Normal/Visual) | Toggle the coding-agent terminal anywhere (in an active review tab or as a standalone per-tab panel rooted at the tab's `getcwd()`) without quitting it (`bufhidden = "hide"`, so `:q`, `<C-q>`, `<M-q>`, and `<leader>A` hide only the window while the agent keeps running; lazy-loads `toggleterm.nvim` when installed for `TermOpen` maps and shading), optionally selecting `claude` or `codex` directly. With a Visual selection or Ex range, opens/focuses the panel and bracketed-pastes a `[file:L1-L2](/abs/path:L1-L2)` link without submitting |
| `:AvaReview send` (default key: `gS`) | Preview the exact count of unsent local threads in a confirmation dialog, then auto-submit them to the coding agent (preserving focus in your review buffer) |
| `:AvaReview prepass` | Ask the agent to critique the current comparison and write shared findings |
| `:AvaReview prep` | Ask the agent to prepare a guide, summary, test plan, and explainers |
| `:AvaReview retarget` | Resume a paused review at the current checkout and comparison |
| `:AvaReview close` | Stop the engine and close the tab |

The left sidebar panel acts as a vertical-only collapsible menu:

| Key | What it does |
| --- | --- |
| `j` / `k` | Move selection down / up across selectable rows |
| `h` / `<Left>` | Collapse directory or jump to its parent directory |
| `l` / `<Right>` | Expand a collapsed directory or step into its first child |
| `<CR>` / `o` | Open the selected file or review view, including Diff guide (`<CR>` also toggles directories) |
| `<C-t>` | Open the selected file or review view in a new duplicated review tab (including a fresh agent session if open) |
| `<C-v>` | Open the selected file or review view in a vertical split |
| `<C-x>` | Open the selected file or review view in a horizontal split |
| `r` | Rename or move the file or directory under the cursor (inline input + automatic LSP import updates) |
| `a` | Create a new file or directory (inline input; trailing `/` creates a directory + LSP `willCreateFiles`/`didCreateFiles`) |
| `v` | Toggle viewed for the file or directory (recursively across subdirectories) under the cursor |
| `u` | Show only files and directories that still need review (`UNVIEWED` or `DISMISSED`), or click the `filter: [u]` pill in the sidebar header. Press again to show the full tree. The filter is tab-specific (inherited on `:tabnew` / `<C-t>`, kept across `gP`, and not written to disk) |
| `?` | Show the keyboard shortcuts cheatsheet |

When `review-prep` has prepared companion files, **Diff guide** appears in the
sidebar. Its badge shows viewed progress for reviewable groups or `!` if the
structured guide needs attention. These read-only views refresh as the XDG
review directory changes. Use `ava-review state-path --comparison <scope>`
to locate the directory and **Open Walkthrough PDF** to see rendered figures.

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
via `:AvaReview push`.

The top of the panel shows a reviewed-files progress bar (`█`/`░` with
`X/Y (Z%)`) above `Conversation`, a clickable `comments: [github] (gm)` /
`comments: [local] (gm)` comment-mode pill (showing `comments: [local]` in
unlinked local reviews) right above the clickable `filter: [u]` pill, and prefixes review counts with
`dirty · ↑N ↓M` when the worktree has uncommitted changes, `↑N ↓M` when ahead
or behind the pull request's remote head, or `[read-only]` after engine
recovery fallback. Changed file rows show `✎` (`AvaReviewModified`, linked to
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
| `gc` (normal/visual) | `<Plug>(ava-review-comment)` | New draft or local comment on the cursor line or visual range. When the view can take only one comment, `gc` opens that comment: a file comment on a sidebar file or a non-diff stream row, and a standalone PR comment in Diff summary, Conversation, or on those sidebar rows |
| `gC` (normal/visual) | `<Plug>(ava-review-suggest-comment)` | New draft comment pre-filled with a `suggestion` block |
| `gf` | `<Plug>(ava-review-file-comment)` | New file-level draft or local comment, including the file under the cursor in the sidebar |
| `gF` | `<Plug>(ava-review-full-diff)` | Return to the full branch diff view |
| `gv` | `<Plug>(ava-review-toggle-viewed)` | Toggle viewed for the current file (advancing to the next unviewed file when marking viewed) |
| `gt` | `<Plug>(ava-review-thread-popup)` | Open the floating thread popup at the cursor |
| `]t` / `[t` | `<Plug>(ava-review-next-thread)` / `<Plug>(ava-review-prev-thread)` | Jump to the next / previous review thread |

Across all review buffers (diffs, base splits, stream, PR sidebar panel, and PR conversation):

| Key | `<Plug>` mapping | What it does |
| --- | --- | --- |
| `gp` | `<Plug>(ava-review-pr-comment)` | New standalone PR conversation comment, separate from the pending review |
| `gm` | `<Plug>(ava-review-comment-mode)` | Toggle the session's sticky default comment mode between `[github]` and `[local]` (updates statusline, sidebar pill, and future comment boxes) |
| `gP` | `<Plug>(ava-review-toggle-panel)` | Toggle or reopen the diff sidebar panel |
| `<C-w>=` | `<Plug>(ava-review-reset-layout)` | Reset sidebar and agent panel sizes for the visible layout and equalize editor splits (global Normal-mode key: passes through to native `<C-w>=` in tabs without an Ava Review session) |
| `gS` | `<Plug>(ava-review-send-agent)` | Confirm count and auto-submit unsent local threads to the coding agent (keeps focus in review buffer) |
| `gs` | `<Plug>(ava-review-submit-review)` | Open the GitHub review submission modal (confirms action and draft count before publishing) |
| `<leader>A` (normal/visual, global) | `<Plug>(ava-review-toggle-agent)` | Normal mode toggles the coding-agent panel without stopping it (works both inside reviews and as a standalone per-tab panel outside reviews). Visual mode keeps the panel open and inserts a clickable `[file:L1-L2](/abs/path:L1-L2)` reference into the prompt without submitting (works on real files, split base buffers, and diff stream rows) |

Set any entry in `setup({ keys = { ... } })` to `false` (or another key) to
disable or remap the default binding (including `panel_open_tab = "<C-t>"`,
`panel_open_vsplit = "<C-v>"`, and `panel_open_split = "<C-x>"` in the diff
sidebar) while keeping the `<Plug>(ava-review-...)` mappings available. For an
extra visual-mode shorthand (for example `ga`), map it directly to
`<Plug>(ava-review-toggle-agent)` (`vim.keymap.set("x", "ga", "<Plug>(ava-review-toggle-agent)", { remap = true })`).

Running `:tabnew` (or `:tabedit` / `:tab split`) from any panel inside an active
review duplicates that tab (diff sidebar, manual panel widths, `u` filter,
editor splits, and open agent panel) onto the same shared review engine. Each
duplicated tab starts its own fresh coding-agent session when the agent panel is
open, navigates files and panel widths independently, and stays live-synced on
viewed statuses, collapsed directories, and local/GitHub comments. `:AvaReview close`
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
  from the anchored lines, `<C-x><C-o>` (or `nvim-cmp` source `ava_review_mentions`)
  for `@mention` completion, `q` or `<Esc>` (normal) cancel.
- **PR conversation (`:AvaReview conversation`)**: `c` new PR comment, `r` reply to
  local PR thread, `e` edit own comment, `d` delete own comment, `p` promote
  local PR thread to GitHub, `s` send local PR thread to agent, `+` toggle
  reaction, `X` retry failed comment, `?` keyboard shortcuts, `q` close.
- **Submit modal (`:AvaReview submit`)**: `1` Comment, `2` Approve, `3` Request
  changes, `e` edit review summary (`<C-s>` save, `q`/`<Esc>` cancel), `<CR>`
  jump to draft under cursor or submit, `<C-s>` submit review, `q` or `<Esc>`
  close.

Semantic highlight groups link to standard Neovim groups with `default = true`
so your colorscheme can override them (`AvaReviewThreadLocal` -> `DiagnosticHint`,
`AvaReviewModified` -> `Special`). Diff highlight groups (`AvaReviewDiffAdd`,
`AvaReviewDiffAddText`, `AvaReviewDiffDelete`, `AvaReviewDiffDeleteText`) compute soft
background-only tints blended from your colorscheme's `Normal` background
alongside curated 256-color `ctermbg` fallbacks and contrast-adjusted
`ctermfg` groups (refreshed automatically on `ColorScheme`, while preserving
explicit user overrides) so native Treesitter syntax highlighting and green/red
diff backgrounds remain legible in both truecolor and 256-color terminals (such
as Termius on iPad).

Restyle PR conversation comment cards through four source groups:
`AvaReviewCommentCard` (card background, linked to `NormalFloat`),
`AvaReviewCommentReplyCard` (linked to `AvaReviewCommentCard`), `AvaReviewCommentRail` (root rail
and rules, linked to `DiagnosticInfo`), and `AvaReviewCommentReplyRail` (reply rail,
rules, and `↳`, linked to `DiagnosticOk`). Card lines take only the card
group's background, so the header's author and date colors and Markdown colors
show through. The gutter groups `AvaReviewCommentGutter` and `AvaReviewCommentReplyGutter`
(rail foreground on card background) and the card line groups
`AvaReviewCommentCardLine` and `AvaReviewCommentReplyCardLine` (card background only) are
derived from them and recomputed on every `ColorScheme`, so they are not
user-overridable. Card text keeps `Normal`'s foreground on the card
background, so with a colorscheme whose float background contrasts poorly with
`Normal`'s text, override `AvaReviewCommentCard`. Reply cards nest by their rail, two
cells right of the root rail, while reply text starts at the same column as
root text. The card rail uses box-drawing characters and assumes
`ambiwidth=single`.

## Statusline

`require("ava-review").statusline()` returns a compact summary of the current tab's
review session (`PR #42 · [github] · dirty ↑1 · 3/8 viewed · 2 drafts · 1 local`),
showing the active sticky comment mode (`[github]` or `[local]`), omitting inactive segments, and adding `[read-only]` or `sync!` when active. It
reads in-memory state in O(1) without loading session modules until a review is
opened and never spawns `git`, `gh`, or RPC calls.

With Neovim's built-in `statusline`:

```lua
vim.o.statusline = "%f %m %= %{v:lua.require('ava-review').statusline()} %l:%c"
```

With [lualine.nvim](https://github.com/nvim-lualine/lualine.nvim):

```lua
require("lualine").setup({
  sections = {
    lualine_x = {
      function()
        return package.loaded["ava-review"] and require("ava-review").statusline() or ""
      end,
    },
  },
})
```

## Worktree sync and recovery

- **Remote head updates**: When a sync sees the pull request's remote `headSha`
  advance and the worktree is strictly behind, `ava-review` stashes tracked and
  untracked edits, fast-forwards with `--ff-only --no-overwrite-ignore`, and
  re-applies the stash. Ahead, diverged, or mid-rebase/merge worktrees are left
  untouched so local history is never rewritten. If re-applying the stash hits
  conflicts, Neovim prompts between `Resolve myself` (opens the first conflicted
  file) and `Ask agent to resolve` (dispatches a conflict round to `:AvaReview agent`
  while keeping the stash entry intact until clean).
- **Crash recovery**: If `ava-review serve` exits unexpectedly mid-review, the
  plugin logs the exit code and stderr tail to
  `stdpath("state")/ava-review/engine-pr-<n>.log` (`0600`) and restarts the engine once
  automatically. A second crash switches the tab into `[read-only]` mode while
  preserving open buffers and unsaved compose drafts.

## CLI

Running `ava-review` with no subcommand on an interactive terminal opens the
CLI Command Palette on stderr with human-readable labels, hover helper text,
and discriminant-first steppers for every subcommand (without a TTY, bare
`ava-review` prints help to stderr and exits non-zero without blocking). Every
subcommand and option also has full flag parity for scripts, CI, and agents:

```sh
ava-review                                         # interactive Command Palette (TTY)
ava-review owners                                  # list viewer and GitHub orgs as JSON
ava-review repos [--owner login] [--limit 100]     # list GitHub repositories as JSON
ava-review prs [--repo owner/name] [--limit 50]    # list open pull requests as JSON
ava-review checkout --pr 42 [--repo owner/name]    # check out PR #42 (auto-clones when outside a repo)
ava-review state-path --pr 42 --repo owner/name    # print PR state directory
```

## Agent CLI

Ava Review shares `threads.json` and `viewed.json` with the review skills under
`$XDG_STATE_HOME/ava-review/<repo-key>/<branch-key>/<scope-key>/` (default
`$HOME/.local/state`). To locate a review, run
`ava-review state-path --comparison <scope>` from its worktree. GitHub cache,
queues, and session details live in the review's `.ava-review/` directory.
Ava Review archives inactive legacy sessions in the repo bucket's
`.ava-review/legacy/` directory and imports the matching session on open.

| `:AvaReview local` argument | Comparison |
| --- | --- |
| Omitted | Default base, or an open PR for this worktree |
| Base ref | Merge base against the checked-out worktree |
| `.` | HEAD against the worktree, including untracked files |
| `working` | Index against the worktree, including untracked files |
| `staged` | HEAD against the index in read-only buffers. Use `gf` there to open the worktree file |

Send, Prepass, and Prep invoke `review-respond`, `review-critique`, and
`review-prep` for the exact comparison. The agent terminal provides
`AVA_REVIEW_DIR` and `AVA_REVIEW_COMPARISON` plus the compatibility
`AVA_REVIEW_SOCKET` and `AVA_REVIEW_PR` values. If the skills are unavailable,
use the CLI commands:

```sh
ava-review guide
ava-review threads --local
ava-review reply <thread-id> --body "..."
ava-review prepass-write --input findings.json
```

The CLI talks to a live daemon when available and otherwise edits the shared
threads document under `threads.lock`. Use `--comparison <scope>` for an
explicit offline target.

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
