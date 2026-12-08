-- Prepared Markdown documents in session-scoped scratch buffers.
local companion = require("ava-review.companion")
local scratch = require("ava-review.views.companion_buffer")
local header = require("ava-review.render.panel.header")

local M = {}
local namespace = vim.api.nvim_create_namespace("ava-review-companion-document")

local function build_metadata_lines(artifact, diagnostic)
    local lines = {}
    if artifact then
        lines[1] = { { header.one_line(artifact.path), "AvaReviewMuted" } }
        if artifact.modifiedAt then
            lines[#lines + 1] = { { "modified " .. artifact.modifiedAt, "AvaReviewMuted" } }
        end
    end
    if diagnostic then
        lines[#lines + 1] = { { header.one_line(diagnostic), "AvaReviewThreadFailed" } }
    end
    return lines
end

local function paint(state, artifact, diagnostic)
    local views = {}
    for _, window in ipairs(vim.fn.win_findbuf(state.buf)) do
        views[window] = vim.api.nvim_win_call(window, vim.fn.winsaveview)
    end
    local text = state.text or ""
    scratch.set_lines(state.buf, companion.split_document_text(text), text:sub(-1) == "\n")
    vim.api.nvim_buf_clear_namespace(state.buf, namespace, 0, -1)
    local metadata = build_metadata_lines(artifact, diagnostic)
    if #metadata > 0 then
        vim.api.nvim_buf_set_extmark(state.buf, namespace, 0, 0, {
            virt_lines = metadata, virt_lines_above = true,
        })
    end
    for window, saved in pairs(views) do
        local pending = state.restore and state.restore[window]
        local restored = pending or saved
        if restored.topline == 1 then
            restored.topfill = #metadata
        end
        vim.api.nvim_win_call(window, function()
            vim.fn.winrestview(restored)
        end)
    end
    if state.text ~= nil then
        state.restore = nil
    end
end

local function request_document(session, kind, state, artifact)
    state.request_id = (state.request_id or 0) + 1
    local request_id = state.request_id
    if not artifact or artifact.status ~= "ready" then
        paint(state, artifact, artifact and companion.build_diagnostic_text(artifact) or "Review directory unavailable.")
        return
    end
    if session.is_read_only then
        companion.warn_read_only_refresh(session)
        paint(state, artifact, "The review engine is read-only. Showing cached text.")
        return
    end
    paint(state, artifact)
    local function is_current()
        local info = companion.get_companion(session.view)
        return not session.closing and not session.is_read_only and state.request_id == request_id
            and vim.api.nvim_buf_is_valid(state.buf) and info and info.reviewDir == state.review_dir
    end
    companion.request_document(session, kind, function(result)
        if is_current() and type(result) == "table" and result.path == artifact.path and type(result.text) == "string" then
            state.text = result.text
            paint(state, vim.tbl_extend("force", artifact, { modifiedAt = result.modifiedAt }))
        end
    end, function(error)
        if is_current() then
            paint(state, artifact, error and error.message or "Could not read the prepared document.")
        end
    end)
end

local function is_valid(state)
    return state and vim.api.nvim_buf_is_valid(state.buf)
end

--- Displays a prepared document, keeping its cached text when a refresh fails.
function M.show(session, kind, options)
    if not session or session.closing then
        return
    end
    local metadata = companion.get_companion(session.view)
    local artifact = companion.get_artifact(session.view, kind)
    if not artifact then
        return companion.open_document(session, kind)
    end
    options = options or {}
    session.companion_docs = session.companion_docs or {}
    local state = session.companion_docs[kind]
    if not is_valid(state) then
        if session.is_read_only and options.initial_text == nil then
            return require("ava-review.session").report_read_only(session)
        end
        local key = require("ava-review.session").buf_key(session)
        local name = ("ava-review://companion/%s/%s"):format(kind, key)
        local buffer = scratch.create_buffer(name, function() M.close(session, kind) end)
        state = { buf = buffer, text = options.initial_text, review_dir = metadata.reviewDir }
        session.companion_docs[kind] = state
    elseif state.review_dir ~= metadata.reviewDir then
        state.text = nil
        state.review_dir = metadata.reviewDir
    end
    local window = scratch.show(session, state.buf, options)
    if options.restore_view then
        state.restore = { [window] = options.restore_view }
    end
    request_document(session, kind, state, artifact)
end

--- Refreshes changed open documents and invalidates cached text on retarget.
function M.refresh(session, kinds)
    if session.closing then
        return
    end
    local metadata = companion.get_companion(session.view)
    local review_dir = metadata and metadata.reviewDir or nil
    for kind, state in pairs(session.companion_docs or {}) do
        if is_valid(state) then
            local changed_directory = state.review_dir ~= review_dir
            if changed_directory then
                state.review_dir = review_dir
                state.text = nil
                state.restore = nil
            end
            if changed_directory or vim.tbl_contains(kinds or {}, kind) then
                request_document(session, kind, state, companion.get_artifact(session.view, kind))
            end
        end
    end
end

--- Returns the kind of the given session's companion buffer, if any.
function M.find_kind_by_buffer(session, buffer)
    for kind, state in pairs(session.companion_docs or {}) do
        if state.buf == buffer then
            return kind, state.text
        end
    end
end

--- Wipes one prepared document, or every document when the review closes.
function M.close(session, kind)
    local states = session and session.companion_docs or {}
    for candidate, state in pairs(states) do
        if not kind or candidate == kind then
            states[candidate] = nil
            scratch.close(state.buf)
        end
    end
end

return M
