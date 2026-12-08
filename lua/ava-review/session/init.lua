-- Pull-request and local worktree review sessions: one shared `ReviewCore`
-- engine per review, with lightweight per-tab `TabSession` facades in `by_tab`.
local buffer_key_module = require("ava-review.session.buf_key")
local clone = require("ava-review.session.clone")
local session_core = require("ava-review.session.core")
local crash = require("ava-review.session.crash")
local engine = require("ava-review.session.engine")
local panel = require("ava-review.views.panel")
local progress = require("ava-review.session.progress")
local request = require("ava-review.session.request")

local M = {}

--- The open sessions, keyed by tab page handle. A session is registered only
--- once its panel and engine are up.
M.by_tab = {}

local function ava_review()
    return require("ava-review")
end

--- The session open in the current tab, or nil, for the commands that act on
--- the current review.
function M.current()
    return M.by_tab[vim.api.nvim_get_current_tabpage()]
end

--- Runs `action(session)` for the current tab's review session, or reports an
--- error when no pull request or local review is open in the current tab.
function M.with_current(action)
    local session = M.current()
    if not session then
        return ava_review().error("no pull request is open in this tab")
    end
    return action(session)
end

--- Unique buffer-name suffix for `session`: numeric PR number (disambiguated as
--- `<number>-tab<tab>` for sibling tabs of the same review, or `<repo>-<number>`
--- for cross-repo PR number collisions) or `local-<tab>`.
function M.buf_key(session)
    return buffer_key_module.build_buf_key_from_session(M, session)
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
function M.request(session, method, params, on_result, on_error, options)
    return request.send(M, session, method, params, on_result, on_error, options)
end

--- Wipes the empty buffer `tabnew` made for `session`, unless it was named,
--- edited or is still on screen.
local function wipe_placeholder(session)
    session_core.wipe_clean_unnamed_buffer(session.placeholder_buf)
end

local OPTIONAL_TAB_VIEWS = {
    "ava-review.views.conversation",
    "ava-review.views.companion_doc",
    "ava-review.views.guide",
    "ava-review.comments.popup",
    "ava-review.comments.compose",
    "ava-review.views.submit",
    "ava-review.agent",
    "ava-review.views.loading",
}

local function close_optional_views(session)
    for _, module_name in ipairs(OPTIONAL_TAB_VIEWS) do
        local view_module = package.loaded[module_name]
        if view_module and view_module.close then
            view_module.close(session)
        end
    end
end

local function shutdown_session_engine(session, core)
    if core then
        return engine.shutdown_core(core)
    end
    progress.cancel_stream_progress(session)
    if session.client then
        session.client:request("shutdown", nil, function() end)
        session.client:stop()
    end
end

--- Detaches a single review tab, stopping its tab-local views and agent
--- terminal. Shuts down the shared engine only when no sibling tabs remain.
function M.forget_tab(session, should_close_tab)
    if not session or session.closing then
        return
    end
    session.closing = true
    local core = session_core.get_core(session)
    progress.cancel_tab(session)
    if M.by_tab[session.tab] == session then
        M.by_tab[session.tab] = nil
    end
    if core == nil or session_core.detach_tab(core, session.tab) then
        shutdown_session_engine(session, core)
    end
    close_optional_views(session)
    require("ava-review.views.stream").close(session)
    require("ava-review.views.diff").detach(session)
    require("ava-review.views.layout").detach(session)
    panel.close(session)
    local tab = session.tab
    if
        (should_close_tab or not session.ready)
        and vim.api.nvim_tabpage_is_valid(tab)
        and #vim.api.nvim_list_tabpages() > 1
    then
        vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(tab))
    end
    wipe_placeholder(session)
end

local function forget_all_tabs(session, should_close_tab)
    session_core.for_each_tab(session, function(tab_session)
        M.forget_tab(tab_session, should_close_tab)
    end)
end

--- Forgets the sessions whose tab was closed, e.g. by `:tabclose`.
function M.forget_closed_tabs()
    M.cancel_closed_pending_tabs()
    for tab, session in pairs(M.by_tab) do
        if not vim.api.nvim_tabpage_is_valid(tab) then
            M.forget_tab(session)
        end
    end
end

local function spawn_engine(session)
    return engine.spawn(M, session, M.forget_tab)
end

local function setup_session_autocmds()
    local augroup = vim.api.nvim_create_augroup("ava-review-session", { clear = true })
    vim.api.nvim_create_autocmd("TabClosed", {
        group = augroup,
        callback = M.forget_closed_tabs,
    })
    vim.api.nvim_create_autocmd("VimLeavePre", {
        group = augroup,
        callback = function()
            engine.stop_unique_clients(M.by_tab)
        end,
    })
    clone.attach(M, augroup)
    return augroup
end

local function open_or_reuse_session_tab(pending_session)
    local is_reusing = pending_session ~= nil and vim.api.nvim_tabpage_is_valid(pending_session.tab)
    if is_reusing then
        local is_switched, switch_error = pcall(vim.api.nvim_set_current_tabpage, pending_session.tab)
        if not is_switched then
            M.forget_tab(pending_session)
            ava_review().error("could not switch to loading tab: " .. crash.build_clean_text_from_raw(switch_error))
            return nil, nil, false
        end
        return pending_session.tab, nil, true
    end
    clone.with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    return vim.api.nvim_get_current_tabpage(), vim.api.nvim_get_current_buf(), false
end

local function prepare_session_tab(info, pending_session)
    local loading = require("ava-review.views.loading")
    local initial_view = (type(info.title) == "string" and info.title ~= "")
        and { pr = { number = info.number, title = info.title } }
        or {}
    local tab, placeholder_buffer, is_reusing = open_or_reuse_session_tab(pending_session)
    if not tab then
        return nil
    end
    local core = session_core.create_core({
        mode = "pr",
        number = info.number,
        repo = info.repo,
        worktree = info.worktree,
        view = initial_view,
    })
    local session = session_core.create_tab_session(core, tab, {
        target_table = is_reusing and pending_session or nil,
        placeholder_buf = placeholder_buffer,
    })
    session.process = nil
    -- Escaped: Ex commands expand `%` and `#` in a path.
    local is_tcd_ok, tcd_error = pcall(vim.cmd.tcd, vim.fn.fnameescape(info.worktree))
    if not is_tcd_ok then
        M.forget_tab(session)
        ava_review().error("could not enter worktree: " .. crash.build_clean_text_from_raw(tcd_error))
        return nil
    end
    local is_empty_current = require("ava-review.session.clone.snapshot").is_clean_empty_buffer(vim.api.nvim_get_current_buf())
    if session.loading then
        loading.update(session, { number = info.number, title = info.title, stage = 2, detail = "" })
    elseif not is_reusing or is_empty_current then
        session.placeholder_buf = session.placeholder_buf or vim.api.nvim_get_current_buf()
        loading.open(session, { number = info.number, title = info.title, stage = 2 })
        wipe_placeholder(session)
    end
    return session
end

--- Creates, registers, and returns a new `TabSession` in `tab` sharing `core`
--- with sibling review tabs. Called by `ava-review.session.clone` when cloning an
--- active review tab.
function M.attach_tab_session(core, tab, options)
    setup_session_autocmds()
    local tab_session = session_core.create_tab_session(core, tab, options)
    M.by_tab[tab] = tab_session
    require("ava-review.views.diff").attach(tab_session)
    require("ava-review.views.layout").attach(tab_session)
    return tab_session
end

--- Opens a tab for a checked-out PR and starts its engine, reusing an existing
--- `pending_session` loading tab when provided.
--- info: { worktree, repo = "owner/name", number, title? }.
function M.start(info, pending_session)
    ava_review().define_highlights()
    setup_session_autocmds()
    local session = prepare_session_tab(info, pending_session)
    if not session then
        return
    end
    require("ava-review.views.diff").attach(session)
    require("ava-review.views.layout").attach(session)
    -- Registered only once the panel and the engine are up, so a failure here
    -- never leaves a half-built session for `:AvaReview open` to refocus.
    local is_opened, open_error = pcall(panel.open, session)
    if not is_opened then
        M.forget_tab(session)
        return ava_review().error("could not open the panel: " .. tostring(open_error))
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
--- across all sibling tabs of `session`. Called by `ava-review.views.panel` after
--- `setCollapsed` so collapsing or expanding a directory syncs every panel
--- without opening or refreshing diff streams.
function M.show_panel_only(session, view)
    local normalized_view = normalize_session_view(session, session.view, view)
    session.view = normalized_view
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        panel.render(tab_session, normalized_view)
    end
end

local function refresh_tab_views_after_show(tab_session, did_commits_change)
    local stream = require("ava-review.views.stream")
    if not tab_session.stream_opened then
        -- The first time only, and never over a file the reviewer opened.
        tab_session.stream_opened = true
        stream.show(tab_session, { only_if_free = true })
    else
        stream.refresh(tab_session)
    end
    local diff = require("ava-review.views.diff")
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
        require("ava-review.session.open_local").upgrade_local_session_to_pr(session, normalized_view.pr)
    end
    session.view = normalized_view
    local did_commits_change = M.have_commits_changed(previous_view, normalized_view)
    local should_redraw_code = (has_synced_pr or has_local_context) and not session.is_read_only
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        panel.render(tab_session, normalized_view)
        if should_redraw_code then
            refresh_tab_views_after_show(tab_session, did_commits_change)
        end
    end
end

--- Updates `session`'s views and error reporting in response to engine notifications.
function M.on_notification(session, method, params)
    require("ava-review.session.events").on_notification(session, method, params, M.show)
end

local function is_session_registered(candidate)
    for _, tab_session in ipairs(session_core.list_tabs(candidate)) do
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
    crash.on_unexpected_exit(session, code, stderr, {
        forget = M.forget_tab,
        forget_all = forget_all_tabs,
        spawn = spawn_engine,
        is_registered = is_session_registered,
    })
end

require("ava-review.session.open").attach(M)
require("ava-review.session.open_local").attach(M, {
    setup_session_autocmds = setup_session_autocmds,
    forget = M.forget_tab,
    spawn_engine = spawn_engine,
})
require("ava-review.session.commands").attach(M, M.forget_tab)
require("ava-review.session.comments").attach(M)

return M
