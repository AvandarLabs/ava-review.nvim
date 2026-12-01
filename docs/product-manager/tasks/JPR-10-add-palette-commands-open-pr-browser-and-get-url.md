---
id: JPR-10
title: Add command palette commands to open PR in browser and get PR URL
status: backlog
priority: none
assignee: jpsyx
labels: [feature]
estimate:
project:
milestone:
cycle:
parent:
github:
blocked_by: []
created: 2026-11-27
updated: 2026-11-27
---

# JPR-10: Add command palette commands to open PR in browser and get PR URL

## Description

Add two new commands to the Command Palette (and corresponding `:Jpr` subcommands):

1. **Open PR in browser:** Opens the active session's GitHub pull request URL in the default web browser.
2. **Get PR URL:** Retrieves the active session's GitHub pull request URL (displaying it and copying it to the clipboard in Neovim, and printing it cleanly to stdout if exposed in the `jpr-review` CLI).

Both commands should gracefully inform the user when no PR-backed session is active (for example, in a local-only review session with no linked GitHub PR).

## Acceptance criteria

- [ ] A new command palette entry opens the active session's PR URL in the default browser (via `vim.ui.open` in Neovim).
- [ ] A second command palette entry gets the active session's PR URL (copies it to the clipboard and notifies the user in Neovim; prints the URL to stdout if added to `jpr-review`).
- [ ] Both commands follow the Interactive Command Palette & Schema-to-TUI Invariant: human-readable display label paired with `[<id>]`, concise 1-sentence helper text, full non-interactive command parity, and schema completeness tests passing.
- [ ] When invoked without an active GitHub PR session (no session or local-only review), both commands fail gracefully with a clear user-facing message instead of crashing or opening a broken URL.
- [ ] Relevant documentation (README, command docs, and cheatsheet if applicable) is updated in the same change.
- [ ] Automated Lua specs (and Rust tests if CLI parity is added) cover both commands, URL resolution, and non-PR error handling.

## Notes

### Pointers (as of 2026-11-27)

- `lua/jpr/commands/schema/init.lua` and `lua/jpr/commands/schema/predicates.lua`: register both new `:Jpr` commands in the declarative command schema with human-readable labels, concise helper text, and any session-availability predicates.
- `lua/jpr/session/commands.lua` and `lua/jpr/session/init.lua`: resolve the active session's PR URL (from `session.repo` + `session.number` or `session.view.pr`) and wire the command handlers (`vim.ui.open` for browser, clipboard + `jpr.notify` for getting the URL).
- `crates/jpr-review/src/tui_schema/specs.rs` and `crates/jpr-review/src/tui_schema/tests/`: check whether both commands should also have `jpr-review` CLI subcommands per the Schema-to-TUI Invariant in `AGENTS.md` (stdout data / stderr conversation per `docs/rules/cli-ux.md`).
- `tests/lua/palette_and_open_picker_spec.lua`: enforces `:Jpr` command schema completeness; add tests for the new commands and their handlers here or in a dedicated command spec.
- `docs/protocol.md`: check `SessionView` (`pr` fields) if an explicit `url` field from GitHub is needed (e.g., for GitHub Enterprise hosts vs `https://github.com/<owner>/<repo>/pull/<number>`).

### Log

- 2026-11-27 created.
