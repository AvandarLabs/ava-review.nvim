-- Per-tab standalone coding-agent host registry outside review sessions,
-- with clean environment isolation, layout reconciliation, and tab/exit cleanup.
local M = {}

local REVIEW_ENV_KEYS = {
    "AVA_REVIEW_SOCKET",
    "AVA_REVIEW_PR",
    "AVA_REVIEW_DIR",
    "AVA_REVIEW_COMPARISON",
}

--- Active standalone agent hosts keyed by tabpage handle.
M.by_tab = {}

local cleanup_augroup = nil

--- Returns a copy of `base_env` (defaulting to `vim.fn.environ()`) with all
--- Ava Review session environment variables stripped.
function M.create_clean_env(base_env)
    local source_env = type(base_env) == "table" and base_env or vim.fn.environ()
    local clean_env = {}
    for key, value in pairs(source_env) do
        clean_env[key] = value
    end
    for _, key in ipairs(REVIEW_ENV_KEYS) do
        clean_env[key] = nil
    end
    return clean_env
end

--- Stops and removes the standalone agent host belonging to `tab`.
function M.close_tab(tab)
    local host = M.by_tab[tab]
    if not host or host.closing then
        return
    end
    host.closing = true
    M.by_tab[tab] = nil
    local agent = package.loaded["ava-review.agent"]
    if agent and agent.close then
        agent.close(host)
    end
    local layout = package.loaded["ava-review.views.layout"]
    if layout and layout.detach then
        layout.detach(host)
    end
end

--- Stops and removes every standalone agent host across all tabs.
function M.close_all()
    for _, tab in ipairs(vim.tbl_keys(M.by_tab)) do
        M.close_tab(tab)
    end
end

local function close_invalid_tabs()
    for _, tab in ipairs(vim.tbl_keys(M.by_tab)) do
        if not vim.api.nvim_tabpage_is_valid(tab) then
            M.close_tab(tab)
        end
    end
end

local function ensure_cleanup_autocmds()
    if cleanup_augroup ~= nil then
        return
    end
    cleanup_augroup = vim.api.nvim_create_augroup("ava-review-standalone-agent", { clear = true })
    vim.api.nvim_create_autocmd("TabClosed", {
        group = cleanup_augroup,
        callback = close_invalid_tabs,
    })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group = cleanup_augroup,
        callback = M.close_all,
    })
end

--- Finds the standalone agent host owning the current terminal buffer
--- (supporting breakout tabs) or the current tabpage, or returns `nil`.
function M.find_for_current()
    local current_buffer = vim.api.nvim_get_current_buf()
    if vim.bo[current_buffer].buftype == "terminal" then
        for _, host in pairs(M.by_tab) do
            if host.agent and host.agent.buf == current_buffer then
                return host
            end
        end
    end
    local current_tab = vim.api.nvim_get_current_tabpage()
    local tab_host = M.by_tab[current_tab]
    if tab_host then
        return tab_host
    end
    for _, host in pairs(M.by_tab) do
        if host.agent and host.agent.buf == current_buffer then
            return host
        end
    end
    return nil
end

--- Returns the existing standalone host for `tab` (defaulting to the current
--- tabpage), creating and attaching lifecycle/layout hooks when absent.
function M.get_or_create_for_tab(tab)
    local target_tab = tab or vim.api.nvim_get_current_tabpage()
    local existing = M.by_tab[target_tab]
    if existing and not existing.closing then
        return existing
    end
    ensure_cleanup_autocmds()
    local host = {
        tab = target_tab,
        worktree = vim.fn.getcwd(),
        is_standalone = true,
        agent = nil,
    }
    M.by_tab[target_tab] = host
    require("ava-review.views.layout").attach(host)
    return host
end

return M
