# Agent Rules

## Stack

- This project is a pull-request review engine written in Rust (edition 2024,
  a Cargo workspace under `crates/`) plus a Neovim plugin in Lua (`lua/`,
  `plugin/`). There is no web server and no browser.
- **The dependency rule is binding.** Generic crates (`crates/review-*`) never
  depend on Neovim, Lua, a terminal UI library, or a frontend crate. Review
  rules live in Rust; Lua only draws view models and manages windows. Read
  [`docs/architecture.md`](docs/architecture.md) before adding a module, and
  [`docs/protocol.md`](docs/protocol.md) before changing a request or event.
- The binary crate `crates/ava-review` is the composition root: clap (derive)
  for the command-line surface, anyhow errors with context, and a thin
  `src/main.rs`.
- Every command is reachable with flags alone. On an interactive TTY, bare
  `ava-review` opens the declarative Command Palette (`crates/cli-tui` +
  `crates/ava-review/src/tui_schema/`), and subcommands missing required inputs
  run their interactive stepper (with `crates/ava-review/src/prompt.rs` for
  line-prompt fallback and non-TTY flag errors); `serve` takes only flags when
  driven non-interactively because its stdin is the protocol.
- Tasks live in the `justfile` (`just --list`). Every recipe is a single
  command you could type by hand. `just check` runs formatting, clippy, the
  Rust tests and the Lua specs.

## Shared review protocol

Write shared `threads.json` and `viewed.json` through the locked canonical store.
Keep viewer-only state under the reserved `.ava-review/` directory. Refresh
vendored schemas and conformance fixtures with
`scripts/review-protocol/sync-fixtures.sh`; preserve their upstream bytes.

## Interactive Command Palette & Schema-to-TUI Invariant

**This invariant is binding for every command and option change.**

- Every command and option in **both** `:AvaReview` (alias `:AvaRev`, schema under `lua/ava-review/commands/schema/`)
  and `ava-review` (`crates/ava-review/src/tui_schema/`) MUST be registered in
  its declarative command schema so it is interactively launchable from the
  Command Palette (bare `:AvaReview` / `:AvaRev` in Neovim, bare `ava-review` on a TTY).
- Every schema entry MUST define:
  1. A human-readable display label (never just the raw command literal) paired
     with `[<id>]`.
  2. Concise helper text (at most 1 sentence unless the option is genuinely
     confusing), shown on hover in menus (indented dim second line underneath
     only the hovered item) and on every stepper screen.
  3. Smart prefilled or preselected defaults wherever inferable from context.
  4. Discriminant-first step ordering with `when` predicates whenever a boolean
     or enum controls downstream options, so irrelevant steps are skipped and
     abandoned branch answers are pruned on completion.
  5. Neovim-conventional keyboard controls:
     - Command Palette (type-to-filter): opens ready to type to fuzzy-filter
       commands by label or `[id]`, `<C-j>`/`<Down>` and `<C-k>`/`<Up>` move
       selection, `<C-u>` clears the entire filter input, `<CR>`/`<Tab>`
       confirm, `<S-Tab>` Back (when applicable), `<C-c>` closes immediately
       from Insert or Normal mode in Neovim (and in CLI), and `<Esc>` drops to
       Normal mode in Neovim (where `j`/`k`/`gg`/`G`/`l`/`h`/`q`/`<Esc>`/`<C-c>`
       work) and closes in CLI.
     - Normal-mode stepper menus and toggles: `j`/`k`/`<Down>`/`<Up>` move,
       `h`/`<Left>`/`<S-Tab>` Back, `l`/`<Right>`/`<Tab>`/`<CR>` Confirm or
       Forward, `gg`/`<Home>` first item, `G`/`<End>` last item, `q`/`<Esc>`
       Cancel.
     - Insert-mode text inputs: prefilled smart default, `<Left>`/`<Right>`
       cursor movement, `<S-Tab>` Back, `<Tab>`/`<CR>` Validate & Forward,
       `<Esc>` to Normal mode then `q`/`<Esc>` Cancel.
  6. Full non-interactive flag and argument parity so scripts, pipes, CI, and
     coding agents never hit interactive prompts.
- Schema completeness is enforced by automated unit tests in both Rust
  (`crates/ava-review/src/tui_schema/tests/`) and Lua
  (`tests/lua/palette_and_open_picker_spec.lua`).
- A command alias is an extra typed name for an existing command, tracked in
  `COMMAND_ALIASES` inside `lua/ava-review/commands/schema/init.lua`. It resolves to the
  canonical id before dispatch. It is not a palette entry, a completion
  candidate, or a new schema command. Document aliases in the README and
  `docs/` only.

## Keybinding / Shortcut Conventions

**This four-tier convention is binding for every new or modified Neovim keybinding.**

1. **Editor buffers (`g`-prefix by default):** Shortcuts active in editable
   review buffers (changed files, split base buffers, non-changed worktree
   files, and review-wide session shortcuts bound across review buffers) MUST
   be `g`-prefixed (short for GitHub, e.g., `gc`, `gC`, `gf`, `gp`, `gm`, `gF`, `gv`,
   `gt`, `gS`, `gs`, `gP`; never `gg`) to avoid colliding with user Neovim
   bindings. Standard Vim bracket-jump pairs (`]x` / `[x`, currently `]t` /
   `[t`) are the only non-`g` editor navigation exception, and explicitly
   approved global tab-aware built-in window-command overrides (currently
   `reset_layout = "<C-w>="`, falling through to native `<C-w>=` outside review
   tabs) are tracked in `APPROVED_WINDOW_OVERRIDES`. Every editor or
   session default MUST live in `M.defaults.keys` (`lua/ava-review/init.lua`), route
   through a `<Plug>(ava-review-*)` mapping (`plugin/ava-review.lua`), and remain remappable
   or disableable (`false`) via `setup({ keys = ... })`.
2. **Leader-key shortcuts (`<leader>`):** Reserved strictly for opening panels
   or modals for only the most common interactions: the Command Palette and the
   Agent Panel (`palette = "<leader>a"` and `toggle_agent = "<leader>A"`).
   **Never assume or invent new `<leader>` shortcuts:** adding or changing any
   `<leader>` default MUST be explicitly requested by the user.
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
   Explicitly approved configurable diff-sidebar-only open shortcuts
   (`panel_open_tab = "<C-t>"`, `panel_open_vsplit = "<C-v>"`, and
   `panel_open_split = "<C-x>"`, never bound in editable buffers) are tracked in
   `APPROVED_PANEL_SHORTCUTS` and route through `<Plug>(ava-review-panel-open-*)`.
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

## Documentation

- Use `docs/` for architectural notes, design decisions, functionality
  overviews, and checklists (for example `docs/<topic>.md`). These docs exist
  so future humans and LLMs can learn the codebase quickly without having to
  read all of the source.
- **Keep the docs current as you build. This is a rule, not a suggestion.**
  Whenever you add, change, or remove a feature, module, route, data model, or
  architectural boundary, create or update the relevant file(s) in `docs/` as
  part of the same change. Treat updating the docs as part of the definition of
  done, not an afterthought.
  - New capability or subsystem: add or extend the `docs/` file that covers it.
  - Changed behavior, API, schema, or architecture: update the affected doc so
    it reflects reality. Do not leave stale descriptions behind.
  - Removed feature: delete or revise the parts of `docs/` that described it.
- Write docs at a high level: what a module or feature does, how the pieces fit
  together, and why the key decisions were made. Do not restate the code
  line by line.
- Before writing code, read the relevant files in `docs/` first (see
  "Implementation approaches").
- If Context7 MCP is configured, use it to reference the most up-to-date
  documentation of any library when you need it.

## Scope

- Only implement what is requested. Do not fix other bugs, clean up any other
  code, or do any refactors outside of what you were specifically asked to do.
- Only modify the files or directories that you are told to work on.
- If you absolutely must make modifications outside of the scope of
  files/directories you were told, then output a list of the files you changed
  that were outside of the requested scope of files. Include a 1-sentence
  explanation for each file about what changed.

## Implementation approaches

Before writing code:

- Determine which files in `docs/` are relevant to read.
- Determine which available skills are relevant. Run
  `npx skills list` to see what this project has installed.
- Determine which tests, if any, need to be written to test the requested
  functionality.

**Implement functionality using red/green TDD by default:**

1. **Red**: write a failing test that describes the desired behavior, and run
   it to confirm it fails for the expected reason before writing any
   implementation.
2. **Green**: write the minimum implementation needed to make the test pass,
   and run the test to confirm it passes.
3. **Refactor**: clean up the implementation while keeping the tests green.

As a rule, do not write implementation code before there is a failing test for
it. You may skip TDD only when writing a test adds no real value, for example:

- The change is trivial (e.g. copy tweaks, styling, renaming, config).
- The only test you could write would be redundant with existing coverage.
- The test would be tautological, asserting the implementation restates itself
  (e.g. simply checking that a variable is set, or that a hardcoded variable
  actually has the value we wrote).

When in doubt, write the test.

## Plan completion & phase status checklist

### Mandatory code review and review-prep walkthrough after implementing a plan

1. **Run `/avandar-code-review`:** Whenever you finish implementing a plan and
   resolving all loose ends, automatically run `/avandar-code-review`
   (`avandar-code-review` skill) across the branch. Fix every violation
   surfaced by the review, run `just check` to verify the workspace is
   completely green, and **commit the review changes** on the working branch.
2. **Run `review-prep` Prepare for the exact comparison.** After
   `/avandar-code-review` is green and any fixes are committed, run
   `/review-prep <base>` (`$review-prep <base>` in Codex) from the worktree
   root, for example `/review-prep main`. Prepare writes the guide, summary,
   test plan, explainer threads, and any first walkthrough under the XDG
   review directory. Request a text-only walkthrough for the archive.
   If Prepare reports that the existing walkthrough may be stale, explicitly
   run `/review-prep walkthrough <base>` before archiving.
3. **Archive only the walkthrough Markdown.** Locate the directory with
   `ava-review state-path --comparison <base>` or the skill's reported
   `reviewDir`. Copy its `walkthrough.md` to `docs/code-walkthroughs/`:
   - With a milestone: `docs/code-walkthroughs/{YYYY-MM-DD}_m{N}-{short-plan-title}.md`
   - Without a milestone: `docs/code-walkthroughs/{YYYY-MM-DD}_{short-plan-title}.md`
   Commit the Markdown on the working branch before reporting ready for
   full-branch human review. Keep PDFs, captures, and other review files
   in the XDG review directory.

Run `just skills-install` to restore locked skills in a fresh worktree.
Until the deferred [skill swap](docs/review-protocol-roadmap-status.md#follow-ups),
use an available `review-prep` installation or a read-only local copy.

### Phase status checklist

At the end of **every phase of work** (writing a spec, writing a plan,
finishing implementation, resolving loose ends, completing
`/avandar-code-review`, or completing `review-prep` and archiving the
walkthrough), include this status checklist at the bottom of your response so
the user can immediately see where the work stands when returning to a session:

- Use `- [ ]` for phases that are not done yet.
- Use a green check (`- ✅`) for completed phases.
- Keep the final `"Ready for full-branch review, awaiting approval"` item
  marked with a red X (`- ❌`) until **every** previous item is checked off
  with `✅`.
- Once all six preceding items are `✅`, switch that final item from `❌` to
  `👍`.
- **Readiness gate:** Do not ask for a full-branch human review until both
  `/avandar-code-review` and `review-prep` Prepare (including copying and
  committing the walkthrough in `docs/code-walkthroughs/`) are finished and
  checked off (`✅`), and `just check` passes.

In-progress example (after writing the plan):

```markdown
- ✅ Spec written
- ✅ Plan written
- [ ] Full plan implemented
- [ ] Resolved loose ends
- [ ] Finished avandar code review
- [ ] Finished review-prep and code walkthrough
- ❌ Ready for full-branch review, awaiting approval
```

Ready-for-review example (after `/avandar-code-review`, `review-prep` Prepare, and
saving the walkthrough to `docs/code-walkthroughs/` are committed and verified):

```markdown
- ✅ Spec written
- ✅ Plan written
- ✅ Full plan implemented
- ✅ Resolved loose ends
- ✅ Finished avandar code review
- ✅ Finished review-prep and code walkthrough
- 👍 Ready for full-branch review, awaiting approval
```

## Build, test, lint

A Rust toolchain ([rustup.rs](https://rustup.rs)) builds and tests the engine;
the Lua specs also need Neovim on `PATH`.
`just` is optional (`cargo install just`): every recipe is one command you can
also type by hand.

```sh
# run the engine (bare on a TTY opens the Command Palette; non-TTY prints help)
cargo run -p ava-review -- --help                    # just run --help
cargo run -p ava-review -- state-path --pr 7 --repo octo/widgets

# the Rust tests: every crate, with the shared fakes and port contracts
cargo test --workspace --all-features                # just test

# the Lua specs, in a clean headless Neovim
./scripts/test-lua.sh                                # just test-lua

# lint clean (clippy pedantic + nursery are on, warnings are errors)
cargo clippy --workspace --all-targets --all-features -- -D warnings   # just lint

# format
cargo fmt --all                                      # just fmt

# everything that has to pass before a change lands
just check
```

## General Code Style & Formatting

## Comments

- Do not use em dashes (—). Prefer a colon for explanations, or a hyphen (-)
  as a short dash for aside explanations where you would have used an em dash.
- Use block comments or docstrings to document exported or public interfaces,
  constants, objects, functions, and classes.

## Naming conventions

- Follow naming conventions for the language you are using.
- Use descriptive variable names with auxiliary verbs (e.g., isLoading,
  hasError).
- Avoid abbreviated names, such as `val`, use the full word `value`, unless
  this were to cause a naming collision with another variable in scope.
- Avoid vague names like `next`, `prev`, or `n`, that don't say what the
  variable actually actually holds. Always include a noun, such as `nextPage`,
  `prevRow` or `numPeople`.
- Builder functions for objects or classes should be named `create{Type}`.
  E.g. `createUser`
- Builder functions for strings or primitives should be named `build{Thing}`.
  E.g. `buildRoleKey`
- Builder functions that take some seed data to build an output should use the
  `*From{Seed}` format. E.g. `createUserFromId` or `buildKeyFromRole`
- Conversion or cast functions should use "to". E.g. `roleToDisplayLabel`
  or `app_type_to_key`.

## Functions & Logic

- Keep functions short (<= 45 lines).
- Extract logic into utility functions if:
  - The function will be too long otherwise
  - The logic will be reused

## Language & framework rules

The rules for this project's language and frameworks live in `docs/rules/`:

- [`docs/rules/rust.md`](docs/rules/rust.md): how Rust is written here. No
  `unsafe`, clippy clean with pedantic and nursery on, decisions in pure
  functions, one module per file.
- [`docs/rules/cli-ux.md`](docs/rules/cli-ux.md): how the tool talks, whatever
  it is written in. Stdout is data and stderr is the conversation, every action
  is scriptable, every value a person omits is asked for, every color is
  semantic.
- [`docs/rules/cli-rust.md`](docs/rules/cli-rust.md): where those rules live in
  this Rust code: `crates/cli-tui` and `crates/ava-review/src/tui_schema/` for
  the interactive Command Palette and steppers, `crates/ava-review/src/prompt.rs`
  for line-prompt fallback and non-TTY flag errors, and
  `crates/ava-review/src/theme.rs` for color.

## PR smoke tests

Some behavior can only be checked against real GitHub (the viewed mutations,
`baseRefOid`, DISMISSED, comment sync). This section is standing permission to
run such a smoke test without asking first, inside these limits:

- **Only this repository.** Open the smoke test PR against this repo and no
  other. Pass `--repo` explicitly to every `gh` call, and check first that
  `origin` is this repo. Never run a smoke test against any other repository.
- **Everything is new.** Use a new branch (for example `chore/smoke-<topic>`),
  a new worktree (through `wt`, never raw `git worktree`) and a new PR. Never
  reuse an existing branch, worktree or PR, and never test on one that holds
  real work.
- **Never touch main.** A smoke test never commits to, pushes to, merges into,
  force-pushes to, rebases or deletes `main`, and never edits or closes any PR
  or branch it did not create. The PR it opens targets `main` only as its
  base: it is closed, never merged.
- **Clean up completely.** When the test is done, or if it fails midway, close
  the PR (without merging), delete its remote branch, delete the local branch
  and the worktree, and remove anything else the test created (state
  directories, temporary files, comments, labels). Then check that nothing
  associated with the smoke test is left, and report what was removed.
- Inside the smoke test PR you may do whatever the test needs: mark files
  viewed, push more commits to its branch, and write comments, replies,
  reviews and labels. These actions act only on the smoke test PR. If a step
  could affect anything else, stop and ask.

## Agent skills

- This project's agent skills are installed by `npx skills` from
  `skills-lock.json`; never install or copy skills by hand.
- **Never create or edit anything under `.agents/`, `.claude/skills/`,
  `.cursor/skills/`, or `.opencode/`.** Those directories are generated, and
  they are gitignored: `skills-lock.json` is the only skills file in git.
- `just skills-install` restores them after a clone.
  `npx skills list` lists what is installed,
  `just skills-install` is the same step run on demand, and
  `just skills-update` upgrades everything to the latest.
- `just skills-update` runs `scripts/skills/update-skills.sh`, which updates
  everything in the lock.
- To add or remove a skill, use `npx skills add` / `npx skills remove` and
  commit the resulting `skills-lock.json` change in the same commit.
- The wrapper lives in `scripts/skills`. See [`docs/skills.md`](docs/skills.md)
  before changing it.
