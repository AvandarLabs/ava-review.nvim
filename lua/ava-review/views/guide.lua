-- Structured guidance and Markdown fallback for a single review tab.
local companion = require("ava-review.companion")
local predicates = require("ava-review.commands.schema.predicates")
local render = require("ava-review.render.guide")
local scratch = require("ava-review.views.companion_buffer")
local main_window = require("ava-review.views.main_window")

local M = {}
local namespace = vim.api.nvim_create_namespace("ava-review-diff-guide")

local function is_valid(state)
    return state and vim.api.nvim_buf_is_valid(state.buf)
end

--- Checks whether this tab has a visible guide buffer.
function M.is_visible(session)
    local state = session.guide
    return is_valid(state) and #vim.fn.win_findbuf(state.buf) > 0
end

local function find_cursor_line(rows, previous_row)
    if previous_row then
        for index, row in pairs(rows) do
            if row.kind == previous_row.kind and row.path == previous_row.path and row.n == previous_row.n then
                return index
            end
        end
    end
end

local function restore_window(window, saved, state, built)
    local previous_row = state.rows[saved.lnum]
    local row = find_cursor_line(built.rows, previous_row)
    local next_view = vim.deepcopy(saved)
    next_view.lnum = row or math.min(saved.lnum, #built.lines)
    next_view.topline = math.max(1, math.min(next_view.lnum, saved.topline + next_view.lnum - saved.lnum))
    vim.api.nvim_win_call(window, function()
        vim.fn.winrestview(next_view)
    end)
end

local function paint(session, state)
    local windows = {}
    for _, window in ipairs(vim.fn.win_findbuf(state.buf)) do
        windows[window] = vim.api.nvim_win_call(window, vim.fn.winsaveview)
    end
    local protocol = session.view.protocol or {}
    local built = render.build(session.view, {
        fallback_text = state.fallback_text,
        fallback_error = state.fallback_error,
        can_prep = predicates.is_prep_executable({
            has_session = true, is_read_only = session.is_read_only,
            has_identity = protocol.identity ~= nil, is_paused = protocol.isPaused,
        }),
    })
    scratch.set_lines(state.buf, built.lines, true)
    vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
    for _, highlight in ipairs(built.highlights) do
        vim.api.nvim_buf_set_extmark(state.buf, namespace, highlight.line, highlight.col_start, {
            end_col = highlight.col_end, hl_group = highlight.group,
        })
    end
    for window, view in pairs(windows) do
        restore_window(window, view, state, built)
    end
    state.rows = built.rows
end

local function request_fallback(session, state, path)
    state.requested = true
    local request_id = state.request_id
    local function is_current()
        local metadata = companion.get_companion(session.view)
        return not session.closing and not session.is_read_only and is_valid(state)
            and session.guide == state and metadata and metadata.reviewDir == state.review_dir
            and state.request_id == request_id
    end
    companion.request_document(session, "guideMarkdown", function(document)
        if is_current() and type(document) == "table" and document.path == path and type(document.text) == "string" then
            state.fallback_text = document.text
            paint(session, state)
        end
    end, function(error)
        if is_current() then
            state.fallback_error = error and error.message or "Could not read guide.md."
            paint(session, state)
        end
    end)
end

--- Redraws an existing guide and refetches fallback text only when needed.
function M.refresh(session, kinds)
    local state = session.guide
    if session.closing or not is_valid(state) then
        return
    end
    local metadata = companion.get_companion(session.view)
    local directory = metadata and metadata.reviewDir or nil
    local invalidated = state.review_dir ~= directory or vim.tbl_contains(kinds or {}, "guideJson")
        or vim.tbl_contains(kinds or {}, "guideMarkdown")
    if invalidated then
        state.review_dir = directory
        state.request_id = state.request_id + 1
        state.fallback_text = nil
        state.fallback_error = nil
        state.requested = false
    end
    if not M.is_visible(session) then
        if invalidated then
            paint(session, state)
        end
        return
    end
    local artifact = companion.get_artifact(session.view, "guideMarkdown")
    local uses_fallback = metadata and not metadata.guide and artifact and artifact.status == "ready"
    if uses_fallback and session.is_read_only and not state.fallback_text then
        companion.warn_read_only_refresh(session)
        state.fallback_error = "The review engine is read-only. Guide Markdown cannot refresh."
    end
    paint(session, state)
    if uses_fallback and not session.is_read_only and not state.requested and state.fallback_text == nil then
        request_fallback(session, state, artifact.path)
    end
end

local function create_state(session, metadata, options)
    local key = require("ava-review.session").buf_key(session)
    local buffer = scratch.create_buffer("ava-review://guide/" .. key, function() M.close(session) end)
    local state = {
        buf = buffer, rows = {}, request_id = 0, review_dir = metadata.reviewDir,
        fallback_text = options.initial_text,
    }
    local function open_file()
        local window = vim.api.nvim_get_current_win()
        local row = state.rows[vim.api.nvim_win_get_cursor(window)[1]]
        if row and row.kind == "file" then
            main_window.edit(session, window, row.path)
        end
    end
    for _, keymap in ipairs({ "<CR>", "o" }) do
        vim.keymap.set("n", keymap, open_file, { buffer = buffer, silent = true })
    end
    vim.api.nvim_create_autocmd("BufWinEnter", {
        buffer = buffer,
        callback = function()
            M.refresh(session)
        end,
    })
    return state
end

--- Opens the dedicated guide without changing sidebar order or viewed state.
function M.show(session, options)
    local metadata = session and companion.get_companion(session.view)
    if not metadata then
        return require("ava-review").error("The Diff Guide is unavailable until the review directory is pinned.")
    end
    options = options or {}
    if not is_valid(session.guide) then
        session.guide = create_state(session, metadata, options)
    elseif session.guide.fallback_error and not session.is_read_only then
        session.guide.fallback_error = nil
        session.guide.requested = false
    end
    local window = scratch.show(session, session.guide.buf, options)
    M.refresh(session)
    if options.restore_view then
        vim.api.nvim_win_call(window, function()
            vim.fn.winrestview(options.restore_view)
        end)
    end
end

--- Closes the guide for the current tab.
function M.close(session)
    local state = session and session.guide
    if state then
        session.guide = nil
        scratch.close(state.buf)
    end
end

return M
