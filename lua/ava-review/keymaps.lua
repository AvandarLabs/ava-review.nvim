-- Global, review-session, and tab-aware keymap binding helpers for `ava-review`.
local M = {}

local RESET_LAYOUT_DESCRIPTION = "Reset Ava Review layout or equalize windows"
local TOGGLE_AGENT_DESCRIPTION = "Toggle coding agent panel or insert visual code reference"
local bound_palette_key = "<leader>a"
local bound_toggle_agent_key = "<leader>A"
local bound_reset_layout_key = "<C-w>="

local function bind_plug_key(buffer, modes, lhs, plug, description)
    if type(lhs) == "string" and lhs ~= "" then
        vim.keymap.set(
            modes,
            lhs,
            plug,
            { buffer = buffer, remap = true, silent = true, nowait = true, desc = description }
        )
    end
end

local function bind_tab_aware_key(buffer, key_lhs, plug_rhs, description)
    if type(key_lhs) ~= "string" or key_lhs == "" then
        return
    end
    vim.keymap.set("n", key_lhs, function()
        local session_module = package.loaded["ava-review.session"]
        if session_module and session_module.current() ~= nil then
            return plug_rhs
        end
        return key_lhs
    end, { buffer = buffer, expr = true, remap = true, silent = true, nowait = true, desc = description })
end

local function bind_palette_key(config)
    if type(bound_palette_key) == "string" and bound_palette_key ~= "" then
        local existing = vim.fn.maparg(bound_palette_key, "n", false, true)
        if existing and existing.rhs == "<Plug>(ava-review-palette)" then
            pcall(vim.keymap.del, "n", bound_palette_key)
        end
    end
    bound_palette_key = nil
    local palette_key = config.keys and config.keys.palette
    if type(palette_key) == "string" and palette_key ~= "" then
        vim.keymap.set("n", palette_key, "<Plug>(ava-review-palette)", {
            remap = true,
            silent = true,
            desc = "Open Ava Review command palette",
        })
        bound_palette_key = palette_key
    end
end

local function find_global_keymap(mode, lhs)
    local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
    for _, entry in ipairs(vim.api.nvim_get_keymap(mode)) do
        if entry.lhsraw == target then
            return entry
        end
    end
    return nil
end

local function bind_toggle_agent_key(config)
    if type(bound_toggle_agent_key) == "string" and bound_toggle_agent_key ~= "" then
        for _, mode in ipairs({ "n", "x" }) do
            local existing = find_global_keymap(mode, bound_toggle_agent_key)
            if existing and existing.rhs == "<Plug>(ava-review-toggle-agent)" then
                pcall(vim.keymap.del, mode, bound_toggle_agent_key)
            end
        end
    end
    bound_toggle_agent_key = nil
    local toggle_key = config.keys and config.keys.toggle_agent
    if type(toggle_key) == "string" and toggle_key ~= "" then
        vim.keymap.set({ "n", "x" }, toggle_key, "<Plug>(ava-review-toggle-agent)", {
            remap = true,
            silent = true,
            desc = TOGGLE_AGENT_DESCRIPTION,
        })
        bound_toggle_agent_key = toggle_key
    end
end

local function bind_reset_layout_key(config)
    if type(bound_reset_layout_key) == "string" and bound_reset_layout_key ~= "" then
        local existing = vim.fn.maparg(bound_reset_layout_key, "n", false, true)
        if existing and existing.desc == RESET_LAYOUT_DESCRIPTION then
            pcall(vim.keymap.del, "n", bound_reset_layout_key)
        end
    end
    bound_reset_layout_key = nil
    local reset_key = config.keys and config.keys.reset_layout
    if type(reset_key) == "string" and reset_key ~= "" then
        vim.keymap.set("n", reset_key, function()
            local session_module = package.loaded["ava-review.session"]
            if session_module and session_module.current() ~= nil then
                return "<Cmd>lua require('ava-review').action('reset_layout')<CR>"
            end
            return "<C-w>="
        end, {
            expr = true,
            remap = false,
            silent = true,
            desc = RESET_LAYOUT_DESCRIPTION,
        })
        bound_reset_layout_key = reset_key
    end
end

--- Binds global `<Plug>(ava-review-palette)` (`<leader>a`),
--- `<Plug>(ava-review-toggle-agent)` (`<leader>A`, Normal and Visual), and
--- tab-aware `reset_layout` (`<C-w>=`), removing previous plugin-owned
--- global mappings when changed or disabled.
function M.bind_global_keys(config)
    bind_palette_key(config)
    bind_toggle_agent_key(config)
    bind_reset_layout_key(config)
end

--- Binds review-wide session keys (`comment`, `pr_comment`, `comment_mode`,
--- `send_agent`, `submit_review`, `toggle_agent`, `toggle_panel`) on `buffer`,
--- skipping any entry set to `false` or empty.
function M.bind_session_keys(config, buffer)
    local keys = config.keys or {}
    bind_plug_key(buffer, "n", keys.comment, "<Plug>(ava-review-comment)", "New comment for the current view")
    bind_plug_key(buffer, "n", keys.pr_comment, "<Plug>(ava-review-pr-comment)", "New standalone PR comment")
    bind_plug_key(buffer, "n", keys.comment_mode, "<Plug>(ava-review-comment-mode)", "Toggle default comment mode (github / local)")
    bind_plug_key(buffer, "n", keys.send_agent, "<Plug>(ava-review-send-agent)", "Send local threads to coding agent")
    bind_plug_key(buffer, "n", keys.submit_review, "<Plug>(ava-review-submit-review)", "Open GitHub review submission modal")
    bind_plug_key(buffer, { "n", "x" }, keys.toggle_agent, "<Plug>(ava-review-toggle-agent)", TOGGLE_AGENT_DESCRIPTION)
    bind_plug_key(buffer, "n", keys.toggle_panel, "<Plug>(ava-review-toggle-panel)", "Toggle diff sidebar panel")
end

--- Binds configured comment, thread, and review session keys in `buffer`
--- to their `<Plug>(ava-review-*)` mappings, skipping any entry set to `false`.
function M.bind_buffer_keys(config, buffer)
    local keys = config.keys or {}
    bind_plug_key(buffer, { "n", "x" }, keys.comment, "<Plug>(ava-review-comment)", "New GitHub draft comment")
    bind_plug_key(buffer, { "n", "x" }, keys.suggest_comment, "<Plug>(ava-review-suggest-comment)", "New GitHub suggestion comment")
    if keys.file_comment ~= "gf" or not vim.b[buffer].ava_review_index_path then
        bind_plug_key(buffer, "n", keys.file_comment, "<Plug>(ava-review-file-comment)", "New file-level GitHub comment")
    end
    bind_plug_key(buffer, "n", keys.full_diff, "<Plug>(ava-review-full-diff)", "Switch to the full branch diff view")
    bind_plug_key(buffer, "n", keys.toggle_viewed, "<Plug>(ava-review-toggle-viewed)", "Toggle viewed for the current file")
    bind_plug_key(buffer, "n", keys.thread_popup, "<Plug>(ava-review-thread-popup)", "Open review thread popup")
    bind_plug_key(buffer, "n", keys.next_thread, "<Plug>(ava-review-next-thread)", "Next review thread")
    bind_plug_key(buffer, "n", keys.prev_thread, "<Plug>(ava-review-prev-thread)", "Previous review thread")
    M.bind_session_keys(config, buffer)
end

--- Binds `keys.full_diff` on non-changed worktree `buffer` so it runs only in
--- active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_full_diff_key(config, buffer)
    bind_tab_aware_key(buffer, config.keys and config.keys.full_diff, "<Plug>(ava-review-full-diff)", "Switch to the full branch diff view")
end

--- Binds `keys.pr_comment` on non-changed worktree `buffer` so it runs only in
--- active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_pr_comment_key(config, buffer)
    bind_tab_aware_key(buffer, config.keys and config.keys.pr_comment, "<Plug>(ava-review-pr-comment)", "New standalone PR comment")
end

--- Binds `keys.comment_mode` on non-changed worktree `buffer` so it runs only
--- in active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_comment_mode_key(config, buffer)
    bind_tab_aware_key(
        buffer,
        config.keys and config.keys.comment_mode,
        "<Plug>(ava-review-comment-mode)",
        "Toggle default comment mode (github / local)"
    )
end

--- Binds `keys.toggle_panel` on non-changed worktree `buffer` so it runs only
--- in active review tabs and falls through to the native key elsewhere.
function M.bind_tab_aware_toggle_panel_key(config, buffer)
    bind_tab_aware_key(buffer, config.keys and config.keys.toggle_panel, "<Plug>(ava-review-toggle-panel)", "Toggle diff sidebar panel")
end

return M
