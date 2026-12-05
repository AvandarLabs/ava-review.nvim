-- Cursor jumps, target file opening, viewed-state toggling, and buffer keymaps
-- for stream buffers (`ava-review.views.stream`).
local main_window = require("ava-review.views.main_window")
local mouse = require("ava-review.mouse")
local render = require("ava-review.render.stream")

local M = {}

local LEFT_MOTION = vim.api.nvim_replace_termcodes("<Left>", true, false, true)
local RIGHT_MOTION = vim.api.nvim_replace_termcodes("<Right>", true, false, true)

--- What `line` of the current window opens: its own target or, inside a
--- closed fold, its file header's, since the hidden line under the cursor is
--- not what the reviewer sees.
local function find_target_at_line(layout, line)
    if vim.fn.foldclosed(line) ~= -1 then
        local file = render.find_file_at_line(layout, line)
        return file and layout.targets[file.line]
    end
    return layout.targets[line]
end

local function jump(session, kind, step)
    local layout = session.stream and session.stream.layout
    if not layout then
        return
    end
    local lines = layout.hunks
    if kind == "files" then
        lines = vim.tbl_map(function(file)
            return file.line
        end, layout.files)
    elseif kind == "threads" then
        lines = layout.thread_lines or {}
    end
    lines = vim.tbl_filter(function(line)
        local closed_start = vim.fn.foldclosed(line)
        if kind == "files" then
            return closed_start == -1 or closed_start == line
        end
        return closed_start == -1
    end, lines)
    local target = render.find_adjacent_line(lines, vim.api.nvim_win_get_cursor(0)[1], step)
    if target then
        vim.api.nvim_win_set_cursor(0, { target, 0 })
    end
end

local function open_target(stream_view, find_stream_window, session)
    local layout = session.stream and session.stream.layout
    local target = layout and find_target_at_line(layout, vim.api.nvim_win_get_cursor(0)[1])
    if not target then
        return
    end
    local stream_window = find_stream_window(session)
    main_window.edit(session, stream_window, target.path, target.line)
    -- A refused path leaves the stream on screen, with its left half.
    local state = session.stream
    if state and vim.api.nvim_win_get_buf(stream_window) ~= state.buffers.main then
        stream_view.close_left_window(session)
    end
end

local function toggle_viewed(session)
    local layout = session.stream and session.stream.layout
    local file = layout and render.find_file_at_line(layout, vim.api.nvim_win_get_cursor(0)[1])
    if not file then
        return
    end
    local current_window = vim.api.nvim_get_current_win()
    local function move_to_next_unviewed(new_layout)
        local next_file = render.find_next_unviewed_file(new_layout, file.line)
        if next_file and vim.api.nvim_win_is_valid(current_window) then
            pcall(vim.api.nvim_win_set_cursor, current_window, { next_file.line, 0 })
        end
    end
    local should_mark_viewed = file.viewed ~= "VIEWED"
    local request_id_when_sent = session.stream.request_id
    session.stream.after_draw = nil
    require("ava-review.session").request(
        session,
        "setViewed",
        { path = file.path, viewed = should_mark_viewed },
        function()
            -- The engine's viewedChanged event comes before this answer, and asks
            -- for the redraw if the stream changed; when none was asked for, or
            -- when unmarking a file, the cursor stays in place.
            local state = session.stream
            if should_mark_viewed and state and state.request_id ~= request_id_when_sent then
                state.after_draw = { request_id = state.request_id, run = move_to_next_unviewed }
            end
        end,
        function()
            if session.stream then
                session.stream.after_draw = nil
            end
        end
    )
end

local function is_stream_window(session, window)
    local state = session and session.stream
    if not state or not window or not vim.api.nvim_win_is_valid(window) then
        return false
    end
    local buffer = vim.api.nvim_win_get_buf(window)
    return buffer == state.buffers.main or buffer == state.buffers.left
end

local function on_double_click(stream_view, session)
    local click = mouse.get_click()
    if not click or not is_stream_window(session, click.winid) or type(click.line) ~= "number" or click.line < 1 then
        return mouse.passthrough("<2-LeftMouse>")
    end
    if vim.api.nvim_get_current_win() ~= click.winid then
        pcall(vim.api.nvim_set_current_win, click.winid)
    end
    mouse.set_cursor_from_click(click.winid, click)
    if vim.fn.foldclosed(click.line) ~= -1 then
        return stream_view.toggle_fold(session, "za")
    end
    stream_view.open_target(session)
end

local function run_horizontal_motion(motion)
    vim.cmd("silent! normal! " .. vim.v.count1 .. motion)
end

local function collapse_header_or_move_left(stream_view, session, fallback_motion)
    local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
    if vim.fn.foldclosed(cursor_line) ~= -1 then
        return
    end
    local layout = session.stream and session.stream.layout
    if layout and render.is_file_header_line(layout, cursor_line) and vim.fn.foldlevel(cursor_line) > 0 then
        return stream_view.toggle_fold(session, "zc")
    end
    run_horizontal_motion(fallback_motion)
end

local function expand_fold_or_move_right(stream_view, session, fallback_motion)
    local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
    local closed_fold_start = vim.fn.foldclosed(cursor_line)
    if closed_fold_start ~= -1 then
        pcall(vim.api.nvim_win_set_cursor, 0, { closed_fold_start, 0 })
        return stream_view.toggle_fold(session, "zo")
    end
    run_horizontal_motion(fallback_motion)
end

local function map_keys(stream_view, session, buffer)
    local function map(lhs, action, description)
        vim.keymap.set("n", lhs, function()
            action(session)
        end, { buffer = buffer, desc = description, nowait = true })
    end
    map("<CR>", stream_view.open_target, "Open the file at this line")
    map("<2-LeftMouse>", function(current_session)
        on_double_click(stream_view, current_session)
    end, "Double-click to open file or toggle fold")
    map("v", stream_view.toggle_viewed, "Toggle viewed and go to the next unviewed file")
    map("]f", function(current_session) stream_view.jump(current_session, "files", 1) end, "Next file")
    map("[f", function(current_session) stream_view.jump(current_session, "files", -1) end, "Previous file")
    map("]h", function(current_session) stream_view.jump(current_session, "hunks", 1) end, "Next hunk")
    map("[h", function(current_session) stream_view.jump(current_session, "hunks", -1) end, "Previous hunk")
    map("h", function(current_session) collapse_header_or_move_left(stream_view, current_session, "h") end, "Collapse file diff on file header or move left")
    map("<Left>", function(current_session) collapse_header_or_move_left(stream_view, current_session, LEFT_MOTION) end, "Collapse file diff on file header or move left")
    map("l", function(current_session) expand_fold_or_move_right(stream_view, current_session, "l") end, "Expand collapsed file diff or move right")
    map("<Right>", function(current_session) expand_fold_or_move_right(stream_view, current_session, RIGHT_MOTION) end, "Expand collapsed file diff or move right")
    map("zo", function(current_session) stream_view.toggle_fold(current_session, "zo") end, "Open folded file diff")
    map("zc", function(current_session) stream_view.toggle_fold(current_session, "zc") end, "Close file diff fold")
    map("za", function(current_session) stream_view.toggle_fold(current_session, "za") end, "Toggle file diff fold")
    vim.keymap.set("n", "?", function()
        require("ava-review.views.cheatsheet").open()
    end, { buffer = buffer, nowait = true, silent = true, desc = "Show Ava Review keyboard shortcuts" })
    require("ava-review").bind_buffer_keys(buffer)
end

--- Attaches `jump`, `open_target`, `toggle_viewed`, and `map_keys` onto `stream_view`.
function M.attach(stream_view, find_stream_window)
    --- Moves the cursor to the next (`step` 1) or previous (-1) file header
    --- (`kind` "files"), hunk ("hunks"), or thread ("threads"), skipping hunks
    --- and threads inside closed folds. Called by stream navigation keymaps in
    --- `map_keys` and by `jump_session_thread` when the stream is focused.
    stream_view.jump = jump

    --- Opens the real worktree file at the cursor line in the main window,
    --- refusing paths that leave the worktree and closing the split stream's
    --- left pane when navigation succeeds. Called by `map_keys` (`<CR>`) and
    --- `on_double_click`.
    stream_view.open_target = function(session)
        return open_target(stream_view, find_stream_window, session)
    end

    --- Toggles the viewed state of the file under the cursor and, after the
    --- stream redraws from marking a file viewed, advances the cursor to the
    --- next unviewed file. Called by `map_keys` (`v`) and by
    --- `toggle_viewed_in_session` when the stream is focused.
    stream_view.toggle_viewed = toggle_viewed

    --- Binds stream buffer keymaps (open target, fold toggles, file/hunk jumps,
    --- viewed toggle, cheatsheet, and review-session keys) on `buffer`. Called
    --- by `get_or_create_stream_buffer` when creating a stream buffer.
    stream_view.map_keys = function(session, buffer)
        return map_keys(stream_view, session, buffer)
    end
end

return M
