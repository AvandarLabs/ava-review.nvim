-- Changed files shown as diffs: extmark overlays on the file itself
-- (unified), or Neovim's diff mode beside a read-only base buffer (split).
-- The engine computes every diff; this only draws it and manages the base
-- windows.
local session_core = require("ava-review.session.core")
local diff_contrast = require("ava-review.views.diff.contrast")
local diff_threads = require("ava-review.views.diff.threads")
local highlights = require("ava-review.highlights")
local overlay = require("ava-review.render.overlay")
local view_mode = require("ava-review.view_mode")
local write_hook = require("ava-review.views.diff.write_hook")

local index_buffer = require("ava-review.views.diff.index_buffer")

local M = {}

local namespace = vim.api.nvim_create_namespace("ava-review-diff")

--- Whether `record` is still what `window` should draw: the session lives and
--- the window still shows the buffer the request was made for.
local function is_current(session, window, record)
    return session.diff ~= nil
        and session.diff.applied[window] == record
        and vim.api.nvim_win_is_valid(window)
        and vim.api.nvim_win_get_buf(window) == record.buf
end

--- Gives up on `window`'s diff after the `fileDiff` for `path` failed: the
--- window is no longer marked drawn, and `path` is not asked for again until
--- `redraw_all` (a toggle or moved commits), so a lasting error does not send
--- a request on every BufEnter. A stale request's failure changes nothing.
local function give_up(session, window, record, path)
    if is_current(session, window, record) then
        session.diff.applied[window] = nil
        session.diff.failed[path] = true
    end
end

--- Shows the file in `window` as a diff in the current mode, unless it already
--- does or its last `fileDiff` failed.
function M.apply(session, window)
    local buffer = vim.api.nvim_win_get_buf(window)
    local path = M.buffer_to_changed_path(session, buffer)
    local mode = view_mode.get()
    local applied = session.diff.applied[window]
    local is_drawn = applied and applied.buf == buffer and applied.mode == mode
    if not path or not session.client or is_drawn or session.diff.failed[path] then
        return
    end
    local record = { buf = buffer, mode = mode }
    session.diff.applied[window] = record
    require("ava-review").bind_buffer_keys(buffer)
    require("ava-review.session").request(session, "fileDiff", { path = path }, function(diff)
        if not is_current(session, window, record) then
            return
        end
        if type(diff) ~= "table" then
            give_up(session, window, record, path)
            return require("ava-review").error(("the engine sent no diff for %s"):format(path))
        end
        require("ava-review").bind_buffer_keys(buffer)
        if diff.isIndexSide == true and vim.b[buffer].ava_review_index_path then
            index_buffer.apply_text(buffer, window, diff)
            index_buffer.bind_open_worktree(session, buffer)
        elseif diff.isDeleted == true then
            vim.bo[buffer].modifiable = false
            vim.bo[buffer].readonly = true
            vim.b[buffer].ava_review_deleted_readonly = true
        elseif vim.b[buffer].ava_review_deleted_readonly == true and vim.b[buffer].ava_review_deleted_path == nil then
            vim.bo[buffer].modifiable = true
            vim.bo[buffer].readonly = false
            vim.b[buffer].ava_review_deleted_readonly = nil
        end
        if diff.binary then
            return require("ava-review").info(("%s is a binary file; it has no diff"):format(path))
        end
        if mode == "unified" then
            M.draw_overlay(buffer, diff, window)
            diff_threads.draw_unified_threads(session, window, buffer, diff)
        else
            M.open_base(session, window, buffer, diff)
        end
    end, function()
        give_up(session, window, record, path)
    end)
end

--- How many removed lines `marks` draw above the buffer's first line.
local function count_lines_above_first(marks)
    local line_count = 0
    for _, mark in ipairs(marks) do
        if mark.line == 0 and mark.opts.virt_lines_above then
            line_count = line_count + #mark.opts.virt_lines
        end
    end
    return line_count
end

--- Scrolls every window showing the top of `buffer` up to the `line_count`
--- virtual lines above its first line, which Neovim otherwise keeps hidden
--- until the user scrolls up (a deleted header, or all of a deleted file).
local function reveal_lines_above_first(buffer, line_count)
    if line_count == 0 then
        return
    end
    for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
        vim.api.nvim_win_call(window, function()
            local view = vim.fn.winsaveview()
            if view.topline == 1 then
                view.topfill = line_count
                vim.fn.winrestview(view)
            end
        end)
    end
end

--- Draws `diff` on `buffer` as extmarks: added lines, changed words, and the
--- removed lines as virtual lines, and attaches viewport foreground contrast.
function M.draw_overlay(buffer, diff, window)
    vim.api.nvim_buf_clear_namespace(buffer, namespace, 0, -1)
    local line_count = vim.api.nvim_buf_line_count(buffer)
    local normal_delete_foreground = highlights.get_contrast_group("Normal", "delete")
    local overlay_options = {
        width = vim.api.nvim_win_get_width(window),
        tabstop = vim.bo[buffer].tabstop,
        removed_fg_group = normal_delete_foreground ~= "Normal" and normal_delete_foreground or nil,
        removed_syntax_by_block = diff_contrast.create_removed_syntax_by_block(buffer, diff),
    }
    local marks = overlay.create_extmarks_from_diff(diff, line_count, overlay_options)
    for _, mark in ipairs(marks) do
        -- A buffer edited since its last save can be shorter than the diff.
        local mark_options = vim.tbl_extend("force", mark.opts, { strict = false })
        pcall(vim.api.nvim_buf_set_extmark, buffer, namespace, mark.line, mark.col, mark_options)
    end
    local added_lines = {}
    for _, added in ipairs(diff.added or {}) do
        local row = added.line - 1
        if row >= 0 and row < line_count then
            added_lines[row] = "add"
        end
    end
    diff_contrast.attach_unified(window, buffer, added_lines)
    reveal_lines_above_first(buffer, count_lines_above_first(marks))
end

local SPLIT_DIFF_WINHIGHLIGHT = "DiffAdd:AvaReviewDiffAdd,DiffChange:AvaReviewDiffAdd,DiffDelete:AvaReviewDiffDelete,DiffText:AvaReviewDiffAddText"
local SPLIT_DIFF_GROUPS = { DiffAdd = true, DiffChange = true, DiffDelete = true, DiffText = true }

local function build_split_winhighlight_from_existing(existing)
    if type(existing) ~= "string" or existing == "" then
        return SPLIT_DIFF_WINHIGHLIGHT
    end
    local preserved = {}
    for _, entry in ipairs(vim.split(existing, ",", { plain = true, trimempty = true })) do
        local source_group = entry:match("^([^:]+):")
        if not SPLIT_DIFF_GROUPS[source_group] then
            preserved[#preserved + 1] = entry
        end
    end
    preserved[#preserved + 1] = SPLIT_DIFF_WINHIGHLIGHT
    return table.concat(preserved, ",")
end

--- Opens `diff`'s base in a read-only window left of `window`, and turns on
--- diff mode in both.
function M.open_base(session, window, buffer, diff)
    local base_buffer = vim.api.nvim_create_buf(false, true)
    -- A second window on the same file makes a second base; the name is only
    -- for display, so a clash is harmless.
    local buffer_key = require("ava-review.session").buf_key(session)
    pcall(vim.api.nvim_buf_set_name, base_buffer, ("ava-review://base/%s/%s"):format(buffer_key, diff.path))
    vim.api.nvim_buf_set_lines(base_buffer, 0, -1, false, overlay.text_to_lines(diff.baseText))
    vim.bo[base_buffer].bufhidden = "wipe"
    vim.bo[base_buffer].modifiable = false
    vim.bo[base_buffer].filetype = vim.bo[buffer].filetype
    vim.b[base_buffer].ava_review_base_path = diff.path
    require("ava-review").bind_buffer_keys(base_buffer)
    local base_window = vim.api.nvim_open_win(base_buffer, false, { split = "left", win = window })
    vim.w[base_window].ava_review_side = true
    local saved_winhighlight = vim.api.nvim_get_option_value("winhighlight", { win = window, scope = "local" })
    session.diff.splits[window] = {
        base_win = base_window,
        base_buf = base_buffer,
        saved_winhighlight = saved_winhighlight,
    }
    for _, diff_window in ipairs({ base_window, window }) do
        local current_winhighlight = vim.api.nvim_get_option_value("winhighlight", { win = diff_window, scope = "local" })
        vim.api.nvim_set_option_value("winhighlight", build_split_winhighlight_from_existing(current_winhighlight), {
            win = diff_window,
            scope = "local",
        })
        vim.api.nvim_win_call(diff_window, function()
            vim.cmd("diffthis")
        end)
        diff_contrast.attach_split(diff_window)
    end
    diff_threads.draw_split_threads(session, base_window, window, base_buffer, buffer, diff)
end

--- Whether any window across `session`'s review tabs still has a diff drawn for `buffer`.
local function is_buffer_drawn(session, buffer)
    for _, tab_session in ipairs(session_core.list_tabs(session)) do
        if tab_session.diff then
            for _, applied in pairs(tab_session.diff.applied) do
                if applied.buf == buffer then
                    return true
                end
            end
        end
    end
    return false
end

--- Stops showing `window`'s file as a diff: clears the overlay (unless another
--- window still shows it: extmarks belong to the buffer), closes the base
--- window and turns diff mode off.
function M.clear(session, window)
    if not session.diff then
        return
    end
    local threads = require("ava-review.views.threads")
    local applied = session.diff.applied[window]
    session.diff.applied[window] = nil
    diff_contrast.detach_window(window)
    diff_threads.set_window_signcolumn(session, window, false)
    session.diff.saved_signcolumn[window] = nil
    if applied and not is_buffer_drawn(session, applied.buf) then
        if vim.api.nvim_buf_is_valid(applied.buf) then
            vim.api.nvim_buf_clear_namespace(applied.buf, namespace, 0, -1)
        end
        diff_contrast.clear_buffer(applied.buf)
        threads.clear_buffer(session, applied.buf)
    end
    local base_split = session.diff.splits[window]
    session.diff.splits[window] = nil
    if not base_split then
        return
    end
    diff_contrast.detach_window(base_split.base_win)
    if base_split.base_buf then
        threads.clear_buffer(session, base_split.base_buf)
    end
    diff_threads.set_window_signcolumn(session, base_split.base_win, false)
    session.diff.saved_signcolumn[base_split.base_win] = nil
    if vim.api.nvim_win_is_valid(base_split.base_win) then
        pcall(vim.api.nvim_win_close, base_split.base_win, true)
    end
    if vim.api.nvim_win_is_valid(window) then
        vim.api.nvim_win_call(window, function()
            vim.cmd("diffoff")
        end)
        vim.api.nvim_set_option_value("winhighlight", base_split.saved_winhighlight or "", {
            win = window,
            scope = "local",
        })
    end
end

--- Brings every window of `session`'s tab in line: one that no longer shows
--- the buffer it was drawn for is cleared, and one showing a changed file
--- gets its diff.
function M.reconcile(session)
    if not session.diff then
        return
    end
    for window, applied in pairs(session.diff.applied) do
        if not vim.api.nvim_win_is_valid(window) or vim.api.nvim_win_get_buf(window) ~= applied.buf then
            M.clear(session, window)
        end
    end
    if not vim.api.nvim_tabpage_is_valid(session.tab) then
        return
    end
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(session.tab)) do
        local buffer = vim.api.nvim_win_get_buf(window)
        if M.buffer_to_changed_path(session, buffer) then
            M.apply(session, window)
        elseif vim.bo[buffer].buftype == "" and vim.api.nvim_buf_get_name(buffer) ~= "" then
            require("ava-review").bind_tab_aware_full_diff_key(buffer)
            require("ava-review").bind_tab_aware_pr_comment_key(buffer)
            require("ava-review").bind_tab_aware_comment_mode_key(buffer)
            require("ava-review").bind_tab_aware_toggle_panel_key(buffer)
        end
    end
end

--- Draws every diff of `session`'s tab again, for a new view mode or new
--- commits.
function M.redraw_all(session)
    if not session.diff then
        return
    end
    -- Clearing a field while traversing is allowed; adding one is not, so
    -- the redraw happens after the loop.
    for window in pairs(session.diff.applied) do
        M.clear(session, window)
    end
    -- A new mode or new commits is worth asking again for a failed diff.
    session.diff.failed = {}
    M.reconcile(session)
end

--- Redraws `buffer`'s unified overlays across all sibling review tabs after a save
--- changed it on disk.
function M.refresh_buffer(session, buffer)
    write_hook.refresh_buffer_across_tabs(M, session, buffer)
end

--- Removes the shared `BufWritePost` augroup owned by `core` when the last tab closes.
function M.detach_core_write_hook(core)
    write_hook.detach_core(core)
end

--- Keeps `session`'s windows drawn as diffs for as long as it lives.
function M.attach(session)
    local group = vim.api.nvim_create_augroup(("ava-review-diff-%d"):format(session.tab), { clear = true })
    -- applied: window to the { buf, mode } it is drawn for; splits: window
    -- to its base window; failed: paths whose fileDiff failed.
    session.diff = { applied = {}, splits = {}, failed = {}, saved_signcolumn = {}, group = group }
    vim.api.nvim_create_autocmd({ "BufWinEnter", "BufEnter", "WinClosed" }, {
        group = group,
        callback = function()
            vim.schedule(function()
                if session.diff and vim.api.nvim_get_current_tabpage() == session.tab then
                    M.reconcile(session)
                end
            end)
        end,
    })
    local core = session_core.get_core(session)
    if core then
        write_hook.attach_core(M, core)
    else
        vim.api.nvim_create_autocmd("BufWritePost", {
            group = group,
            callback = function(event)
                write_hook.on_buffer_write(M, session, event.buf)
            end,
        })
    end
end

--- Clears every diff of `session` and stops following its windows.
function M.detach(session)
    if not session.diff then
        return
    end
    pcall(vim.api.nvim_del_augroup_by_id, session.diff.group)
    for window in pairs(session.diff.applied) do
        M.clear(session, window)
    end
    session.diff = nil
end

require("ava-review.views.diff.paths").attach(M)
diff_threads.attach(M, is_current)

return M
