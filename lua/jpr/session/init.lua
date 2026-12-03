-- Pull-request and local worktree review sessions: one shared `ReviewCore`
-- engine per review, with lightweight per-tab `TabSession` facades in `by_tab`.
local clone = require("jpr.session.clone")
local core_mod = require("jpr.session.core")
local crash = require("jpr.session.crash")
local engine = require("jpr.session.engine")
local panel = require("jpr.views.panel")
local progress = require("jpr.session.progress")
local request = require("jpr.session.request")

local M = {}

--- The open sessions, keyed by tab page handle. A session is registered only
--- once its panel and engine are up.
M.by_tab = {}

local function jpr()
    return require("jpr")
end

--- The session open in the current tab, or nil, for the commands that act on
--- the current review.
function M.current()
    return M.by_tab[vim.api.nvim_get_current_tabpage()]
end

local function sanitize_repo_for_buf_key(repo)
    if type(repo) ~= "string" or repo == "" then
        return nil
    end
    local cleaned = repo:lower():gsub("[^%w%-%._]+", "-")
    return cleaned ~= "" and cleaned or nil
end

local function find_buf_key_owner(session, candidate)
    for tab, existing in pairs(M.by_tab) do
        if existing ~= session and vim.api.nvim_tabpage_is_valid(tab) then
            local existing_key = existing.buf_key_value
                or (type(existing.number) == "number" and tostring(existing.number) or nil)
            if existing_key == candidate then
                return existing
            end
        end
    end
    return nil
end

local function is_buf_key_taken(session, candidate)
    if find_buf_key_owner(session, candidate) ~= nil then
        return true
    end
    return type(M.is_pending_buf_key_taken) == "function" and M.is_pending_buf_key_taken(session, candidate)
end

--- Unique buffer-name suffix for `session`: numeric PR number (disambiguated as
--- `<number>-tab<tab>` for sibling tabs of the same review, or `<repo>-<number>`
--- for cross-repo PR number collisions) or `local-<tab>`.
function M.buf_key(session)
    if type(session) ~= "table" then
        return "local-0"
    end
    if type(session.buf_key_value) == "string" and session.buf_key_value ~= "" then
        return session.buf_key_value
    end
    if type(session.number) ~= "number" then
        local local_key = "local-" .. tostring(session.tab or 0)
        session.buf_key_value = local_key
        return local_key
    end
    local base_key = tostring(session.number)
    local owner = find_buf_key_owner(session, base_key)
    if owner == nil and not is_buf_key_taken(session, base_key) then
        session.buf_key_value = base_key
        return base_key
    end
    if owner == nil or not core_mod.is_same_review(session, owner) then
        local repo_slug = sanitize_repo_for_buf_key(session.repo)
        local repo_key = repo_slug and (repo_slug .. "-" .. base_key) or nil
        if repo_key and not is_buf_key_taken(session, repo_key) then
            session.buf_key_value = repo_key
            return repo_key
        end
    end
    local tab_key = base_key .. "-tab" .. tostring(session.tab or 0)
    session.buf_key_value = tab_key
    return tab_key
end

--- Human-readable label for `session` (`PR #7` or `local review (branch)`).
function M.display_label(session)
    return crash.build_session_label(session)
end

--- Reports that `session` is in read-only mode after an engine crash.
function M.report_read_only(session)
    return request.report_read_only(M, session)
end

--- Sends `method` with `params` to `session`'s engine. `on_result(result)`
--- runs on success; a failure is passed to `on_error`, when given, and
--- reported to the user unless the session is closing (a request still in
--- flight then fails because the engine was stopped on purpose).
function M.request(session, method, params, on_result, on_error, opts)
    return request.send(M, session, method, params, on_result, on_error, opts)
end

local function is_clean_unnamed_buffer(buf)
    return buf and vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf) == "" and not vim.bo[buf].modified
end

--- Wipes the empty buffer `tabnew` made for `session`, unless it was named,
--- edited or is still on screen.
local function wipe_placeholder(session)
    local buf = session.placeholder_buf
    if is_clean_unnamed_buffer(buf) and #vim.fn.win_findbuf(buf) == 0 then
        vim.api.nvim_buf_delete(buf, { force = true })
    end
end

--- Closes an optional view module when it has already been loaded.
local function close_optional_view(module_name, session)
    local view_module = package.loaded[module_name]
    if view_module and view_module.close then
        view_module.close(session)
    end
end

local function shutdown_core(core)
    if not core or core.closing then
        return
    end
    core.closing = true
    progress.cancel_stream_progress(core)
    local diff_view = package.loaded["jpr.views.diff"]
    if diff_view and diff_view.detach_core_write_hook then
        diff_view.detach_core_write_hook(core)
    end
    if core.client then
        core.client:request("shutdown", nil, function() end)
        core.client:stop()
    end
end

--- Detaches a single review tab, stopping its tab-local views and agent
--- terminal. Shuts down the shared engine only when no sibling tabs remain.
local function forget_tab(session, close_tab)
    if not session or session.closing then
        return
    end
    session.closing = true
    local core = core_mod.get_core(session)
    progress.cancel_tab(session)
    if M.by_tab[session.tab] == session then
        M.by_tab[session.tab] = nil
    end
    local is_last_tab = core == nil or core_mod.detach_tab(core, session.tab)
    if is_last_tab then
        if core then
            shutdown_core(core)
        else
            progress.cancel_stream_progress(session)
            if session.client then
                session.client:request("shutdown", nil, function() end)
                session.client:stop()
            end
        end
    end
    close_optional_view("jpr.views.conversation", session)
    close_optional_view("jpr.comments.popup", session)
    close_optional_view("jpr.comments.compose", session)
    close_optional_view("jpr.views.submit", session)
    close_optional_view("jpr.agent", session)
    close_optional_view("jpr.views.loading", session)
    require("jpr.views.stream").close(session)
    require("jpr.views.diff").detach(session)
    require("jpr.views.layout").detach(session)
    panel.close(session)
    local tab = session.tab
    if (close_tab or not session.ready) and vim.api.nvim_tabpage_is_valid(tab) and #vim.api.nvim_list_tabpages() > 1 then
        vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(tab))
    end
    wipe_placeholder(session)
end

local function forget_all_tabs(session, close_tab)
    local tabs = core_mod.list_tabs(session)
    if #tabs == 0 then
        return forget_tab(session, close_tab)
    end
    for _, tab_session in ipairs(tabs) do
        forget_tab(tab_session, close_tab)
    end
end

M.forget_tab = forget_tab

--- Forgets the sessions whose tab was closed, e.g. by `:tabclose`.
function M.forget_closed_tabs()
    M.cancel_closed_pending_tabs()
    for tab, session in pairs(M.by_tab) do
        if not vim.api.nvim_tabpage_is_valid(tab) then
            forget_tab(session)
        end
    end
end

local function spawn_engine(session)
    return engine.spawn(M, session, forget_tab)
end

local function stop_unique_clients_on_exit()
    local stopped = {}
    for _, active in pairs(M.by_tab) do
        active.closing = true
        local core = core_mod.get_core(active)
        if core then
            core.closing = true
        end
        local client = active.client
        if client and not stopped[client] then
            stopped[client] = true
            client:stop()
        end
    end
end

local function setup_session_autocmds()
    local augroup = vim.api.nvim_create_augroup("jpr-session", { clear = true })
    vim.api.nvim_create_autocmd("TabClosed", {
        group = augroup,
        callback = M.forget_closed_tabs,
    })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group = augroup,
        callback = stop_unique_clients_on_exit,
    })
    clone.attach(M, augroup)
    return augroup
end

local function is_empty_unnamed_buffer(buf)
    return is_clean_unnamed_buffer(buf)
        and vim.api.nvim_buf_line_count(buf) == 1
        and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

local function prepare_session_tab(info, pending_session)
    local loading = require("jpr.views.loading")
    local initial_view = (type(info.title) == "string" and info.title ~= "")
        and { pr = { number = info.number, title = info.title } }
        or {}
    local is_reusing = pending_session ~= nil and vim.api.nvim_tabpage_is_valid(pending_session.tab)
    local tab, placeholder_buf
    if is_reusing then
        tab = pending_session.tab
        local is_switched, switch_error = pcall(vim.api.nvim_set_current_tabpage, tab)
        if not is_switched then
            forget_tab(pending_session)
            jpr().error("could not switch to loading tab: " .. crash.build_clean_text_from_raw(switch_error))
            return nil
        end
    else
        clone.with_internal_tabnew(function()
            vim.cmd("tabnew")
        end)
        tab = vim.api.nvim_get_current_tabpage()
        placeholder_buf = vim.api.nvim_get_current_buf()
    end
    local core = core_mod.create_core({
        mode = "pr",
        number = info.number,
        repo = info.repo,
        worktree = info.worktree,
        view = initial_view,
    })
    local session = core_mod.create_tab_session(core, tab, {
        target_table = is_reusing and pending_session or nil,
        placeholder_buf = placeholder_buf,
    })
    session.process = nil
    -- Escaped: Ex commands expand `%` and `#` in a path.
    local is_tcd_ok, tcd_error = pcall(vim.cmd.tcd, vim.fn.fnameescape(info.worktree))
    if not is_tcd_ok then
        forget_tab(session)
        jpr().error("could not enter worktree: " .. crash.build_clean_text_from_raw(tcd_error))
        return nil
    end
    if session.loading then
        loading.update(session, { number = info.number, title = info.title, stage = 2, detail = "" })
    elseif not is_reusing or is_empty_unnamed_buffer(vim.api.nvim_get_current_buf()) then
        session.placeholder_buf = session.placeholder_buf or vim.api.nvim_get_current_buf()
        loading.open(session, { number = info.number, title = info.title, stage = 2 })
        wipe_placeholder(session)
    end
    return session
end

--- Attaches a new `TabSession` in `tab` onto an existing `ReviewCore`,
--- registers it in `M.by_tab[tab]`, and wires tab-local diff and layout hooks.
function M.attach_tab_session(core, tab, opts)
    setup_session_autocmds()
    local tab_session = core_mod.create_tab_session(core, tab, opts)
    M.by_tab[tab] = tab_session
    require("jpr.views.diff").attach(tab_session)
    require("jpr.views.layout").attach(tab_session)
    return tab_session
end

--- Opens a tab for a checked-out PR and starts its engine, reusing an existing
--- `pending_session` loading tab when provided.
--- info: { worktree, repo = "owner/name", number, title? }.
function M.start(info, pending_session)
    jpr().define_highlights()
    setup_session_autocmds()
    local session = prepare_session_tab(info, pending_session)
    if not session then
        return
    end
    require("jpr.views.diff").attach(session)
    require("jpr.views.layout").attach(session)
    -- Registered only once the panel and the engine are up, so a failure here
    -- never leaves a half-built session for `:Jpr open` to refocus.
    local is_opened, open_error = pcall(panel.open, session)
    if not is_opened then
        forget_tab(session)
        return jpr().error("could not open the panel: " .. tostring(open_error))
    end
    spawn_engine(session)
end

--- Whether the pull request's head/base commit or local base SHA moved between
--- `previous_view` and `view`, which changes every diff.
function M.have_commits_changed(previous_view, view)
    local previous_pr, current_pr = previous_view and previous_view.pr, view.pr
    if previous_pr and current_pr then
        if previous_pr.headSha == nil and previous_pr.baseSha == nil then
            return false
        end
        return previous_pr.headSha ~= current_pr.headSha or previous_pr.baseSha ~= current_pr.baseSha
    end
    local previous_local = previous_view and previous_view.localContext
    local current_local = view.localContext
    if previous_local and current_local then
        return previous_local.baseSha ~= current_local.baseSha
    end
    return (previous_local ~= nil and current_pr ~= nil)
end

local function normalize_session_view(session, previous_view, view)
    local normalized_view = view
    if session.is_read_only and type(normalized_view) == "table" then
        normalized_view = vim.tbl_extend("force", normalized_view, { isReadOnly = true })
    end
    local has_synced_pr = type(normalized_view.pr) == "table"
    if
        not has_synced_pr
        and previous_view
        and type(previous_view.pr) == "table"
        and previous_view.pr.headSha == nil
        and previous_view.pr.baseSha == nil
    then
        normalized_view = vim.tbl_extend("force", normalized_view, { pr = previous_view.pr })
    end
    return normalized_view, has_synced_pr
end

--- Stores `view` as the review's latest and redraws only the sidebar panels
--- across all sibling tabs of `session`. Called by `jpr.views.panel` after
--- `setCollapsed` so collapsing or expanding a directory syncs every panel
--- without opening or refreshing diff streams.
function M.show_panel_only(session, view)
    local normalized_view = normalize_session_view(session, session.view, view)
    session.view = normalized_view
    for _, tab_session in ipairs(core_mod.list_tabs(session)) do
        panel.render(tab_session, normalized_view)
    end
end

local function refresh_tab_views_after_show(tab_session, did_commits_change)
    local stream = require("jpr.views.stream")
    if not tab_session.stream_opened then
        -- The first time only, and never over a file the reviewer opened.
        tab_session.stream_opened = true
        stream.show(tab_session, { only_if_free = true })
    else
        stream.refresh(tab_session)
    end
    local diff = require("jpr.views.diff")
    if did_commits_change then
        diff.redraw_all(tab_session)
    else
        diff.reconcile(tab_session)
    end
end

--- Keeps `view` as the review's latest and redraws every sibling tab from it:
--- the panel always, and the stream and diffs once the PR or local context is known.
function M.show(session, view)
    local previous_view = session.view
    local normalized_view, has_synced_pr = normalize_session_view(session, previous_view, view)
    local has_local_context = type(normalized_view.localContext) == "table"
    if has_synced_pr and session.mode == "local" then
        require("jpr.session.open_local").upgrade_local_session_to_pr(session, normalized_view.pr)
    end
    session.view = normalized_view
    local did_commits_change = M.have_commits_changed(previous_view, normalized_view)
    local should_redraw_code = (has_synced_pr or has_local_context) and not session.is_read_only
    for _, tab_session in ipairs(core_mod.list_tabs(session)) do
        panel.render(tab_session, normalized_view)
        if should_redraw_code then
            refresh_tab_views_after_show(tab_session, did_commits_change)
        end
    end
end

--- Updates `session`'s views and error reporting in response to engine notifications.
function M.on_notification(session, method, params)
    require("jpr.session.events").on_notification(session, method, params, M.show)
end

local function is_session_registered(candidate)
    for _, tab_session in ipairs(core_mod.list_tabs(candidate)) do
        if M.by_tab[tab_session.tab] == tab_session and vim.api.nvim_tabpage_is_valid(tab_session.tab) then
            return true
        end
    end
    return false
end

--- Handles `session`'s engine exiting: restarts once mid-review, or switches
--- into read-only mode on a second crash.
function M.on_exit(session, code, stderr, exited_client)
    if session.client ~= nil and exited_client ~= nil and session.client ~= exited_client then
        return
    end
    session.client = nil
    crash.handle_unexpected_exit(session, code, stderr, {
        forget = forget_tab,
        forget_all = forget_all_tabs,
        spawn = spawn_engine,
        is_registered = is_session_registered,
    })
end

require("jpr.session.open").attach(M)
require("jpr.session.open_local").attach(M, {
    setup_session_autocmds = setup_session_autocmds,
    forget = forget_tab,
    spawn_engine = spawn_engine,
})
require("jpr.session.commands").attach(M, forget_tab)
require("jpr.session.comments").attach(M)

return M
