-- Ava Review: review GitHub pull requests in Neovim, backed by the ava-review engine.
local dispatch = require("ava-review.commands.dispatch")
local keymaps = require("ava-review.keymaps")

local M = {}

--- Release version of the Neovim plugin, paired with the ava-review binary.
M.VERSION = "0.11.0"

--- The options `setup` starts from; a user's options override any of them.
M.defaults = {
    -- Optional override path or command for the engine binary; nil uses the
    -- bundled `<plugin_root>/target/release/ava-review` built by `build.lua`.
    binary = nil,
    -- A shell command that creates the PR worktree and prints its path; `{n}` is
    -- the PR number. nil uses the engine's default (git worktree + gh pr checkout).
    worktree_cmd = nil,
    -- Width of the PR panel.
    panel_width = 44,
    -- Interactive agent CLI for `:AvaReview agent`, `:AvaReview send`, and `:AvaReview prepass`:
    -- "claude" or "codex".
    agent = "claude",
    -- Executable name, command string with flags, or argv list for Claude Code.
    claude_cmd = "claude",
    -- Claude Code model passed as `--model` when `claude_cmd` does not set one.
    -- nil omits the flag.
    claude_model = nil,
    -- Claude Code reasoning effort passed as `--effort` when `claude_cmd` does
    -- not set one. nil omits the flag.
    claude_effort = nil,
    -- Executable name, command string with flags, or argv list for Codex.
    codex_cmd = "codex",
    -- Queue follow-up messages instead of steering by default: sends Ctrl+X Enter
    -- (`chat:queueSubmit`) on warm Claude dispatches, and passes Codex `-c`
    -- composer keymap overrides plus Tab submit (skipped if `codex_cmd` sets its
    -- own composer keymap). Set to `false` for standard/steering Enter submits.
    agent_queue_messages = true,
    -- Layout direction for the coding agent terminal: "vertical", "horizontal",
    -- "float", or "tab".
    agent_direction = "vertical",
    -- Width in columns for vertical split; nil computes ~40% of editor columns.
    agent_width = nil,
    -- Whether to lazy-load toggleterm.nvim (if installed) before spawning the
    -- agent terminal so user TermOpen mappings and shading attach automatically.
    agent_load_toggleterm = true,
    -- The diff view until the reviewer flips it with :AvaReview toggle, which is
    -- then remembered: "unified" or "split".
    view = "unified",
    -- Timeout in milliseconds for LSP workspace/willRenameFiles and willCreateFiles.
    lsp_file_ops_timeout_ms = 30000,
    -- Timeout in milliseconds to wait for an LSP client to attach on cold-start rename.
    lsp_attach_timeout_ms = 3000,
    -- Global (`palette`, `toggle_agent`, `reset_layout`) and buffer-local keybindings; set any
    -- entry to false to disable it while keeping its `<Plug>(ava-review-*)` mapping
    -- available.
    keys = {
        palette = "<leader>a",
        reset_layout = "<C-w>=",
        comment = "gc",
        suggest_comment = "gC",
        file_comment = "gf",
        pr_comment = "gp",
        comment_mode = "gm",
        full_diff = "gF",
        toggle_viewed = "gv",
        thread_popup = "gt",
        next_thread = "]t",
        prev_thread = "[t",
        send_agent = "gS",
        submit_review = "gs",
        toggle_agent = "<leader>A",
        toggle_panel = "gP",
        panel_open_tab = "<C-t>",
        panel_open_vsplit = "<C-v>",
        panel_open_split = "<C-x>",
    },
}

--- The options in effect: the defaults merged with what `setup` was given.
--- Every module reads its settings from here.
M.config = vim.deepcopy(M.defaults)

--- The `:AvaReview` subcommands, in the order completion offers them.
M.subcommands = require("ava-review.commands.schema").list_command_ids()

--- Defines the plugin's highlight groups (semantic links and soft diff tints),
--- without replacing user overrides. Runs at `setup` and again when a review
--- starts, so the groups exist even without a `setup` call.
function M.define_highlights()
    require("ava-review.highlights").define_highlights()
end

--- Binds the configured global `<Plug>(ava-review-palette)` (default `<leader>a`),
--- `<Plug>(ava-review-toggle-agent)` (default `<leader>A`), and
--- tab-aware `reset_layout` (default `<C-w>=`) shortcuts, removing any previous
--- plugin-owned mappings when changed or disabled.
function M.bind_global_keys()
    keymaps.bind_global_keys(M.config)
end

--- Configures the plugin from a user's `options` (see `defaults`), for example
--- from `require("ava-review").setup({ worktree_cmd = "wt pr {n}" })`.
function M.setup(options)
    M.config = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), options or {})
    M.define_highlights()
    M.bind_global_keys()
end

--- Active engine binary path or command, defaulting to the bundled release binary.
function M.binary_path()
    return require("ava-review.binary").get_binary_path_from_config(M.config)
end

--- Binds review-wide session keys on `buffer`, skipping any entry set to `false` or empty.
function M.bind_session_keys(buffer)
    keymaps.bind_session_keys(M.config, buffer)
end

--- Binds configured comment, thread, and review session keys in `buffer`.
function M.bind_buffer_keys(buffer)
    keymaps.bind_buffer_keys(M.config, buffer)
end

--- Binds `keys.full_diff` on non-changed worktree `buffer` so it runs only in
--- active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_full_diff_key(buffer)
    keymaps.bind_tab_aware_full_diff_key(M.config, buffer)
end

--- Binds `keys.pr_comment` on non-changed worktree `buffer` so it runs only in
--- active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_pr_comment_key(buffer)
    keymaps.bind_tab_aware_pr_comment_key(M.config, buffer)
end

--- Binds `keys.comment_mode` on non-changed worktree `buffer` so it runs only
--- in active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_comment_mode_key(buffer)
    keymaps.bind_tab_aware_comment_mode_key(M.config, buffer)
end

--- Binds `keys.toggle_panel` on non-changed worktree `buffer` so it runs only
--- in active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_toggle_panel_key(buffer)
    keymaps.bind_tab_aware_toggle_panel_key(M.config, buffer)
end

--- The PR number in a `:AvaReview open` argument: `123`, `#123`, or a pull request URL.
M.parse_pr_arg = dispatch.parse_pr_arg

--- Completes `:AvaReview` / `:AvaRev` subcommands and schema-defined single-step arguments.
function M.complete(arglead, cmdline)
    return dispatch.complete(M.subcommands, arglead, cmdline)
end

--- Tells the user something failed, as a red top-right `ava-review` toast.
function M.error(message)
    return require("ava-review.notify").error(message)
end

--- Warns the user about a non-fatal condition, as an amber top-right `ava-review` toast.
function M.warn(message)
    return require("ava-review.notify").warn(message)
end

--- Confirms a user-initiated action succeeded, as a green top-right `ava-review` toast.
function M.success(message)
    return require("ava-review.notify").success(message)
end

--- Tells the user about an automatic update or status change, as a blue top-right `ava-review` toast.
function M.info(message)
    return require("ava-review.notify").info(message)
end

--- Starts an animated top-right progress toast and returns its lifecycle handle.
function M.progress(message, options)
    return require("ava-review.notify").progress(message, options)
end

--- Short statusline summary for the current tab's review session, or `""`.
function M.statusline()
    local session_module = package.loaded["ava-review.session"]
    if not session_module then
        return ""
    end
    return require("ava-review.render.statusline").build_statusline_from_session(session_module.current())
end

--- Dispatches `:AvaReview` / `:AvaRev` `[subcommand [arg]]` with optional `command_options`.
function M.command(fargs, command_options)
    return dispatch.command(M, fargs, command_options)
end

--- Dispatches a `<Plug>(ava-review-*)` action `name` to the active review session.
function M.action(name)
    return dispatch.action(M, name)
end

return M
