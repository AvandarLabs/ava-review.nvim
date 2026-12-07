-- Shared review core (`ReviewCore`) and per-tab facade (`TabSession`) for
-- multi-tab review sessions sharing a single engine process and review state.
local M = {}

local next_core_id = 0

--- Review-wide fields proxied transparently from every `TabSession` to its
--- shared `ReviewCore`. All other fields remain tab-local.
M.SHARED_CORE_KEYS = {
    client = true,
    view = true,
    worktree = true,
    mode = true,
    number = true,
    repo = true,
    branch = true,
    base_ref = true,
    comparison = true,
    ready = true,
    is_read_only = true,
    has_restarted = true,
    threads_expanded = true,
    compose_destination = true,
    buf_threads = true,
    local_anchor_marks = true,
    checkout_branch = true,
    checkout_branch_known = true,
    stream_progress_handle = true,
    last_stream = true,
}

local TAB_SESSION_MT = {
    __index = function(self, key)
        if M.SHARED_CORE_KEYS[key] then
            local core = rawget(self, "core")
            return core and core[key] or nil
        end
        return nil
    end,
    __newindex = function(self, key, value)
        if M.SHARED_CORE_KEYS[key] then
            local core = rawget(self, "core")
            if core then
                core[key] = value
                return
            end
        end
        rawset(self, key, value)
    end,
}

--- Creates a new shared `ReviewCore` owning one review's engine and synced state.
function M.create_core(fields)
    next_core_id = next_core_id + 1
    local source = type(fields) == "table" and fields or {}
    return {
        id = next_core_id,
        mode = source.mode or "pr",
        number = source.number,
        repo = source.repo,
        worktree = source.worktree,
        branch = source.branch,
        base_ref = source.base_ref,
        comparison = source.comparison,
        client = source.client,
        view = source.view or {},
        ready = source.ready == true,
        is_read_only = source.is_read_only == true,
        has_restarted = source.has_restarted == true,
        closing = false,
        tabs = {},
        primary_agent_tab = nil,
        threads_expanded = source.threads_expanded == true,
        compose_destination = source.compose_destination,
        buf_threads = source.buf_threads or {},
        local_anchor_marks = source.local_anchor_marks or {},
        checkout_branch = source.checkout_branch,
        checkout_branch_known = source.checkout_branch_known == true,
        buf_write_group = nil,
        stream_progress_handle = nil,
        last_stream = nil,
    }
end

local function clear_shared_keys(target)
    for key in pairs(M.SHARED_CORE_KEYS) do
        rawset(target, key, nil)
    end
end

--- Creates (or upgrades `options.target_table` in-place into) a per-tab
--- `TabSession` facade proxying `SHARED_CORE_KEYS` to `core`, and registers it
--- in `core.tabs[tab]`.
function M.create_tab_session(core, tab, options)
    options = type(options) == "table" and options or {}
    local tab_session = type(options.target_table) == "table" and options.target_table or {}
    clear_shared_keys(tab_session)
    rawset(tab_session, "core", core)
    rawset(tab_session, "tab", tab)
    rawset(tab_session, "closing", false)
    rawset(tab_session, "is_cloned", options.is_cloned == true)
    if options.panel_hide_viewed ~= nil then
        rawset(tab_session, "panel_hide_viewed", options.panel_hide_viewed == true)
    end
    if options.pending_clone_widths ~= nil then
        rawset(tab_session, "pending_clone_widths", options.pending_clone_widths)
    end
    if options.stream_opened ~= nil then
        rawset(tab_session, "stream_opened", options.stream_opened == true)
    end
    if options.placeholder_buf ~= nil then
        rawset(tab_session, "placeholder_buf", options.placeholder_buf)
    end
    if options.loading ~= nil then
        rawset(tab_session, "loading", options.loading)
    end
    if options.pending_key ~= nil then
        rawset(tab_session, "pending_key", options.pending_key)
    end
    setmetatable(tab_session, TAB_SESSION_MT)
    if tab ~= nil then
        core.tabs[tab] = tab_session
    end
    return tab_session
end

--- Returns the shared `ReviewCore` for `session_or_core`, or nil for plain-table doubles.
function M.get_core(session_or_core)
    if type(session_or_core) ~= "table" then
        return nil
    end
    local nested = rawget(session_or_core, "core")
    if type(nested) == "table" and type(nested.tabs) == "table" then
        return nested
    end
    if type(session_or_core.tabs) == "table" then
        return session_or_core
    end
    return nil
end

--- Returns all valid, non-closing sibling `TabSession`s belonging to
--- `session_or_core` in ascending tab-handle order. Falls back to `{ session }`
--- for plain-table test doubles without a `ReviewCore`.
function M.list_tabs(session_or_core)
    if type(session_or_core) ~= "table" then
        return {}
    end
    local core = M.get_core(session_or_core)
    if not core then
        if session_or_core.closing then
            return {}
        end
        return { session_or_core }
    end
    local tab_handles = {}
    for tab, tab_session in pairs(core.tabs) do
        if not tab_session.closing and vim.api.nvim_tabpage_is_valid(tab) then
            tab_handles[#tab_handles + 1] = tab
        end
    end
    table.sort(tab_handles)
    local result = {}
    for _, tab in ipairs(tab_handles) do
        result[#result + 1] = core.tabs[tab]
    end
    return result
end

--- Returns whether `session_or_core` has at least one live, valid tab.
function M.has_live_tabs(session_or_core)
    return #M.list_tabs(session_or_core) > 0
end

--- Returns the currently focused tab's session when it belongs to
--- `session_or_core`, otherwise the first valid non-closing tab in `core.tabs`.
function M.find_preferred_tab(session_or_core)
    local tabs = M.list_tabs(session_or_core)
    if #tabs == 0 then
        return nil
    end
    local current_tab = vim.api.nvim_get_current_tabpage()
    for _, tab_session in ipairs(tabs) do
        if tab_session.tab == current_tab then
            return tab_session
        end
    end
    return tabs[1]
end

--- Detaches `tab` from `core.tabs` and returns whether `core` now has zero
--- remaining live tabs.
function M.detach_tab(core, tab)
    if type(core) ~= "table" or type(core.tabs) ~= "table" then
        return true
    end
    core.tabs[tab] = nil
    if core.primary_agent_tab == tab then
        core.primary_agent_tab = nil
    end
    return not M.has_live_tabs(core)
end

--- Whether `first` and `second` belong to the same PR/worktree review.
function M.is_same_review(first, second)
    if type(first) ~= "table" or type(second) ~= "table" then
        return false
    end
    local first_core = M.get_core(first)
    local second_core = M.get_core(second)
    if first_core ~= nil and second_core ~= nil then
        return first_core == second_core
    end
    if type(first.number) == "number" and first.number == second.number then
        local first_repo = type(first.repo) == "string" and first.repo:lower() or ""
        local second_repo = type(second.repo) == "string" and second.repo:lower() or ""
        return first_repo == second_repo
    end
    return false
end

--- Builds the deduplication key for interactive GitHub auth prompts triggered
--- by `sync` errors on `session` or its shared core.
function M.build_sync_auth_key(session)
    local core = M.get_core(session)
    if core ~= nil then
        return "sync:core-" .. tostring(core.id)
    end
    return "sync:" .. tostring(session.tab)
end

--- Runs `action` on every live tab of `target` (or on `target` itself when no
--- live tabs remain).
function M.for_each_tab(target, action)
    local tabs = M.list_tabs(target)
    if #tabs == 0 then
        return action(target)
    end
    for _, tab_session in ipairs(tabs) do
        action(tab_session)
    end
end

--- Force-deletes `buffer` if it is a valid, unnamed, unmodified buffer not
--- currently displayed in any window.
function M.wipe_clean_unnamed_buffer(buffer)
    if
        buffer
        and vim.api.nvim_buf_is_valid(buffer)
        and vim.api.nvim_buf_get_name(buffer) == ""
        and not vim.bo[buffer].modified
        and #vim.fn.win_findbuf(buffer) == 0
    then
        pcall(vim.api.nvim_buf_delete, buffer, { force = true })
    end
end

--- Decodes the final non-blank JSON object line from `stdout`, returning
--- `(decoded_table, last_line)` or `(nil, error_message)` for `command_label`.
function M.parse_last_json_line(stdout, command_label)
    local last_line
    for line in (stdout or ""):gmatch("[^\n]+") do
        if vim.trim(line) ~= "" then
            last_line = line
        end
    end
    if not last_line then
        return nil, ("ava-review %s printed nothing"):format(command_label)
    end
    local is_decoded, info = pcall(vim.json.decode, last_line)
    if not is_decoded or type(info) ~= "table" then
        return nil, ("unexpected %s output: %s"):format(command_label, last_line)
    end
    return info, last_line
end

return M
