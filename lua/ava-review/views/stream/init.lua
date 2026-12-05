-- The stream: every changed file in one scrolling buffer (unified), or in two
-- scroll-bound buffers padded to align (split), in the window beside the
-- panel. The engine builds the rows; render.stream lays them out.
local stream_folds = require("ava-review.views.stream.folds")
local main_window = require("ava-review.views.main_window")
local render = require("ava-review.render.stream")
local view_mode = require("ava-review.view_mode")

local M = {}

local namespace = vim.api.nvim_create_namespace("ava-review-stream")

local function session_module()
    return require("ava-review.session")
end

--- `session`'s stream state: its buffers, the left window, the last build.
function M.state(session)
    session.stream = session.stream or { buffers = {} }
    return session.stream
end

--- Lets go of the left window once it shows something other than the left
--- buffer (the reviewer opened their own buffer there): it is theirs now, so
--- it stops being a side window and is never reused or closed.
local function release_left_window(session)
    local state = session.stream
    local left_window = state and state.left_win
    if not left_window then
        return
    end
    if not vim.api.nvim_win_is_valid(left_window) then
        state.left_win = nil
    elseif vim.api.nvim_win_get_buf(left_window) ~= state.buffers.left then
        vim.w[left_window].ava_review_side = nil
        state.left_win = nil
    end
end

--- The stream's `main` or `left` buffer, made on first use.
local function get_or_create_stream_buffer(session, key)
    local state = M.state(session)
    local existing = state.buffers[key]
    if existing and vim.api.nvim_buf_is_valid(existing) then
        return existing
    end
    local buffer = vim.api.nvim_create_buf(false, true)
    local suffix = key == "left" and "/base" or ""
    local buffer_key = session_module().buf_key(session)
    pcall(vim.api.nvim_buf_set_name, buffer, ("ava-review://stream/%s%s"):format(buffer_key, suffix))
    vim.bo[buffer].filetype = "ava-review-stream"
    vim.bo[buffer].modifiable = false
    M.map_keys(session, buffer)
    if key == "left" then
        -- The left half lives only while its window does, so going back to
        -- unified (or opening a file) leaves no hidden buffer behind.
        vim.bo[buffer].bufhidden = "wipe"
    end
    vim.api.nvim_create_autocmd("BufWinLeave", {
        buffer = buffer,
        callback = function()
            M.restore_window_fold_options(vim.api.nvim_get_current_win())
            vim.schedule(function()
                -- Leaving the stream for a file takes its left half with it;
                -- a buffer opened in the left half makes that window theirs.
                if key == "left" then
                    release_left_window(session)
                else
                    M.close_left_window(session)
                end
            end)
        end,
    })
    state.buffers[key] = buffer
    return buffer
end

--- The window in `session`'s tab that shows the stream, or else the main
--- window. Asked in that order because a left half the reviewer took over
--- is no longer a side window, so `main_window.find` may return it first.
local function find_stream_window(session)
    local buffer = session.stream and session.stream.buffers.main
    if buffer and vim.api.nvim_buf_is_valid(buffer) then
        for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
            if vim.api.nvim_win_get_tabpage(window) == session.tab then
                return window
            end
        end
    end
    return main_window.find(session)
end

--- Whether the stream is on screen.
function M.is_visible(session)
    local buffer = session.stream and session.stream.buffers.main
    return buffer ~= nil and vim.api.nvim_buf_is_valid(buffer) and #vim.fn.win_findbuf(buffer) > 0
end

--- What the stream drawn in `mode` from `session`'s current view is keyed
--- by: a drawn stream whose key differs from the current one is out of date.
local function build_stream_key(session, mode)
    return mode .. "\n" .. render.build_key_from_view(session.view or {})
end

--- The `after_draw` bound to stream request `request_id`, now taken off the
--- state: it runs with that request's answer or not at all.
local function take_after_draw(session, request_id)
    local pending = session.stream and session.stream.after_draw
    if pending and pending.request_id == request_id then
        session.stream.after_draw = nil
        return pending.run
    end
    return nil
end

--- Fetches the full branch diff stream in the current view mode and draws it
--- when the response arrives, ignoring superseded in-flight requests. Optional
--- `options`: `only_if_free` leaves the main window alone when it shows something
--- the reviewer chose; `focus` moves the cursor into the stream.
function M.show(session, options)
    if session.closing then
        return
    end
    local state = M.state(session)
    state.request_id = (state.request_id or 0) + 1
    local request_id = state.request_id
    local mode = view_mode.get()
    -- Record the view/mode key at send time so mid-flight view changes still trigger the next refresh.
    local key = build_stream_key(session, mode)
    if session.loading then
        require("ava-review.views.loading").update(session, { stage = 4 })
    end
    session_module().request(session, "stream", { mode = mode }, function(stream)
        local after_draw = take_after_draw(session, request_id)
        if session.stream and session.stream.request_id == request_id then
            M.draw(session, stream, vim.tbl_extend("force", options or {}, { key = key, after_draw = after_draw }))
            -- A mode toggle while the stream was hidden skipped fetching, so refresh now.
            if view_mode.get() ~= mode then
                M.refresh(session)
            end
        end
    end, function()
        take_after_draw(session, request_id)
        if session.loading then
            require("ava-review.views.loading").close(session)
        end
    end)
end

--- Fetches the stream again if it is on screen and its view or mode
--- changed, or always when `should_force` is set (a file was saved, or the
--- mode changed). If the reviewer opened a file meanwhile, the answer only
--- fills the buffers.
function M.refresh(session, should_force)
    local state = session.stream
    if not state or session.is_read_only or not M.is_visible(session) then
        return
    end
    release_left_window(session)
    if should_force or build_stream_key(session, view_mode.get()) ~= state.key then
        M.show(session, { only_if_free = true })
    end
end

--- Replaces `buffer`'s lines and highlights with `column`'s, keeping each
--- window's cursor line. Optional `options` (`{ worktree? }`) forwards full-file
--- syntax context to `ava-review.views.stream.syntax`.
function M.fill(buffer, column, options)
    local cursors = {}
    for _, window in ipairs(vim.fn.win_findbuf(buffer)) do
        cursors[window] = vim.api.nvim_win_get_cursor(window)
    end
    vim.bo[buffer].modifiable = true
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, column.lines)
    vim.bo[buffer].modifiable = false
    vim.api.nvim_buf_clear_namespace(buffer, namespace, 0, -1)
    for line, group in pairs(column.line_groups) do
        vim.api.nvim_buf_set_extmark(buffer, namespace, line - 1, 0, { line_hl_group = group, priority = 100 })
    end
    for _, highlight in ipairs(column.highlights) do
        vim.api.nvim_buf_set_extmark(buffer, namespace, highlight.line, highlight.col_start, {
            end_col = highlight.col_end,
            hl_group = highlight.group,
            priority = 110,
            strict = false,
        })
    end
    for _, mark in ipairs(column.eol_marks or {}) do
        vim.api.nvim_buf_set_extmark(buffer, namespace, mark.line, 0, {
            virt_text = mark.chunks,
            virt_text_pos = "eol",
            strict = false,
        })
    end
    require("ava-review.views.stream.syntax").apply(buffer, column, options)
    for window, cursor in pairs(cursors) do
        pcall(vim.api.nvim_win_set_cursor, window, { math.max(1, math.min(cursor[1], #column.lines)), 0 })
    end
end

--- Whether `window` shows nothing the reviewer chose: an empty unnamed buffer
--- (a new tab's), the loading buffer, or the stream itself.
local function is_free(session, window)
    local buffer = vim.api.nvim_win_get_buf(window)
    local buffers = session.stream.buffers
    if buffer == buffers.main or buffer == buffers.left then
        return true
    end
    if require("ava-review.views.loading").is_loading_buffer(session, buffer) then
        return true
    end
    return vim.api.nvim_buf_get_name(buffer) == "" and not vim.bo[buffer].modified
end

--- Draws the cached stream immediately into `window` when `session.last_stream`
--- matches the current view and mode, otherwise fetches via `M.show`.
function M.clone_into_window(session, window, clone_options)
    local options = vim.tbl_extend("force", type(clone_options) == "table" and clone_options or {}, { win = window })
    local mode = view_mode.get()
    local expected_key = build_stream_key(session, mode)
    local cached = session.last_stream
    if type(cached) == "table" and cached.key == expected_key and type(cached.data) == "table" then
        return M.draw(session, cached.data, vim.tbl_extend("force", options, { key = expected_key }))
    end
    return M.show(session, options)
end

--- Draws `stream` into its buffers and, unless `draw_options.only_if_free` finds
--- the main window taken, into the windows beside the panel. `draw_options.key`
--- is the view and mode it was fetched for (the current view in the stream's own
--- mode when left out), `draw_options.win` targets a specific editor window when
--- given, and `draw_options.after_draw(layout)` runs once it is on screen. An
--- answer that arrives after the review closed, or its tab went away, is dropped.
function M.draw(session, stream, draw_options)
    if session.closing or not vim.api.nvim_tabpage_is_valid(session.tab) then
        return
    end
    local options = type(draw_options) == "table" and draw_options or {}
    local state = M.state(session)
    local layout = render.create_layout_from_stream(stream, { expanded = session.threads_expanded == true })
    state.layout, state.key = layout, options.key or build_stream_key(session, stream.mode or view_mode.get())
    session.last_stream = { key = state.key, data = stream }
    local main_buffer = get_or_create_stream_buffer(session, "main")
    local buffers = #layout.columns == 2 and { get_or_create_stream_buffer(session, "left"), main_buffer } or { main_buffer }
    local fill_options = { worktree = session.worktree }
    for index, column in ipairs(layout.columns) do
        M.fill(buffers[index], column, fill_options)
    end
    release_left_window(session)
    local explicit_window = (options.win and vim.api.nvim_win_is_valid(options.win)) and options.win or nil
    if options.only_if_free and not is_free(session, explicit_window or find_stream_window(session)) then
        if session.loading then
            require("ava-review.views.loading").close(session)
        end
        return
    end
    local windows = M.place(session, buffers, explicit_window)
    if session.loading then
        require("ava-review.views.loading").close(session)
    end
    for _, window in ipairs(windows) do
        M.set_folds(window, layout.folds)
    end
    if options.focus then
        vim.api.nvim_set_current_win(windows[#windows])
    end
    if options.after_draw then
        options.after_draw(layout)
    end
end

M.foldtext = stream_folds.foldtext
M.restore_window_fold_options = stream_folds.restore_window_fold_options
M.toggle_fold = stream_folds.toggle_fold
M.set_folds = stream_folds.set_folds

--- The stream's look in `window`, local to the stream's buffer: no wrapping,
--- numbers or sign column, single-line manual folds, and, when `is_bound`,
--- scrolling and the cursor bound to the other half.
local function style_window(window, is_bound)
    local function set(name, value)
        vim.api.nvim_set_option_value(name, value, { win = window, scope = "local" })
    end
    stream_folds.apply_window_fold_options(window)
    set("wrap", false)
    set("number", false)
    set("relativenumber", false)
    set("signcolumn", "no")
    set("cursorline", true)
    set("scrollbind", is_bound)
    set("cursorbind", is_bound)
end

--- Shows `buffers` (the main one last) beside the panel: the main buffer in
--- `target_window` (or the main window) and, when split, the left buffer in a
--- bound window on its left. Returns the windows, left to right.
function M.place(session, buffers, target_window)
    local state = M.state(session)
    local target_main_window = (target_window and vim.api.nvim_win_is_valid(target_window)) and target_window
        or find_stream_window(session)
    -- Cleared first: a base window's diffoff would undo the stream's options.
    require("ava-review.views.diff").clear(session, target_main_window)
    vim.api.nvim_win_set_buf(target_main_window, buffers[#buffers])
    if #buffers == 1 then
        M.close_left_window(session)
        style_window(target_main_window, false)
        return { target_main_window }
    end
    if not (state.left_win and vim.api.nvim_win_is_valid(state.left_win)) then
        state.left_win = vim.api.nvim_open_win(buffers[1], false, { split = "left", win = target_main_window })
        vim.w[state.left_win].ava_review_side = true
    end
    vim.api.nvim_win_set_buf(state.left_win, buffers[1])
    style_window(state.left_win, true)
    style_window(target_main_window, true)
    vim.api.nvim_win_call(target_main_window, function()
        vim.cmd("syncbind")
    end)
    return { state.left_win, target_main_window }
end

--- Closes the split stream's left window, which wipes its buffer, unless
--- the reviewer opened their own buffer there.
function M.close_left_window(session)
    release_left_window(session)
    local state = session.stream
    if state and state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
        pcall(vim.api.nvim_win_close, state.left_win, true)
    end
    if state then
        state.left_win = nil
    end
end

--- Closes the stream's left window and wipes its buffers, for a review that
--- ends. The main window stays, empty, for a review whose engine stopped.
function M.close(session)
    local state = session.stream
    if not state then
        return
    end
    M.close_left_window(session)
    for _, buffer in pairs(state.buffers) do
        if vim.api.nvim_buf_is_valid(buffer) then
            main_window.release_windows(buffer)
            pcall(vim.api.nvim_buf_delete, buffer, { force = true })
        end
    end
    session.stream = nil
end

require("ava-review.views.stream.anchors").attach(M)
require("ava-review.views.stream.navigation").attach(M, find_stream_window)

return M
