-- Readiness-gated warm PTY delivery, bracketed paste sanitization, serialized
-- dispatch draining, and Claude Vim-mode VISUAL-only ESC guard before submit.
local command = require("ava-review.agent.command")
local terminal = require("ava-review.agent.terminal")

local M = {}

local BRACKETED_PASTE_ENABLE_SEQ = "\27[?2004h"
local STDOUT_TAIL_MAX_BYTES = #BRACKETED_PASTE_ENABLE_SEQ - 1
local VISUAL_EXIT_DELAY_MS = 50
local DEFAULT_CHORD_DELAY_MS = 50
local DEFAULT_READY_SETTLE_MS = 150
local DEFAULT_CLAUDE_SUBMIT_DELAY_MS = 350
local DEFAULT_SUBMIT_DELAY_MS = 200
local STATUS_LOOKBACK_NON_EMPTY_LINES = 6
local CLAUDE_QUEUE_SUBMIT_BYTES = "\24\r"

local function ava_review()
    return require("ava-review")
end

--- Strips raw ESC bytes from `prompt` and wraps it in bracketed-paste escapes.
function M.build_bracketed_paste_from_prompt(prompt)
    local sanitized = tostring(prompt or ""):gsub("\27", "")
    return "\27[200~" .. sanitized .. "\27[201~"
end

--- Converts a delivery `profile` into the trailing submit byte sequence.
function M.profile_to_submit_bytes(profile)
    if type(profile) == "table" and profile.submitKey == "tab" then
        return "\t"
    end
    return "\r"
end

local function get_agent_kind_from_config(active_config, profile, kind)
    if type(kind) == "string" and kind ~= "" then
        return kind
    end
    if type(profile) == "table" and type(profile.kind) == "string" and profile.kind ~= "" then
        return profile.kind
    end
    return active_config.agent
end

--- Returns the trailing submit byte sequence for `config`, `profile`, and
--- agent `kind`, honoring `config.agent_queue_messages` (default `true`).
function M.get_submit_bytes_from_config(config, profile, kind)
    local active_config = type(config) == "table" and config or ava_review().config
    if active_config.agent_queue_messages == false then
        return "\r"
    end
    local effective_kind = get_agent_kind_from_config(active_config, profile, kind)
    if effective_kind == "claude" then
        return CLAUDE_QUEUE_SUBMIT_BYTES
    end
    if effective_kind == "codex" then
        return "\t"
    end
    return M.profile_to_submit_bytes(profile)
end

--- Computes the inter-keystroke delay in milliseconds for chorded submit
--- sequences (such as Claude Code's Ctrl+X Enter), defaulting to 50 ms.
function M.get_chord_delay_ms(config)
    local active_config = type(config) == "table" and config or ava_review().config
    if type(active_config.agent_chord_delay_ms) == "number" and active_config.agent_chord_delay_ms >= 0 then
        return active_config.agent_chord_delay_ms
    end
    return DEFAULT_CHORD_DELAY_MS
end

--- Computes the paste-to-submit settle delay in milliseconds from `config`,
--- `profile`, and agent `kind`.
function M.get_submit_delay_ms(config, profile, kind)
    local active_config = type(config) == "table" and config or ava_review().config
    if type(active_config.agent_submit_delay_ms) == "number" and active_config.agent_submit_delay_ms >= 0 then
        return active_config.agent_submit_delay_ms
    end
    local profile_delay = (type(profile) == "table" and type(profile.submitDelayMs) == "number")
        and profile.submitDelayMs
        or DEFAULT_SUBMIT_DELAY_MS
    if kind == "claude" then
        return math.max(profile_delay, DEFAULT_CLAUDE_SUBMIT_DELAY_MS)
    end
    return profile_delay
end

--- Whether the bottom status lines of terminal `buffer_id` currently display
--- Claude Code's Vim `-- VISUAL` indicator (`-- VISUAL --` / `-- VISUAL LINE --`)
--- below any `-- NORMAL --` or `-- INSERT --` indicator.
function M.is_buffer_in_visual_mode(buffer_id)
    if not buffer_id or not vim.api.nvim_buf_is_valid(buffer_id) then
        return false
    end
    local total_lines = vim.api.nvim_buf_line_count(buffer_id)
    if total_lines == 0 then
        return false
    end
    local lookback_rows = math.max((vim.o.lines or 40) + 30, 120)
    local start_row = math.max(0, total_lines - lookback_rows)
    local lines = vim.api.nvim_buf_get_lines(buffer_id, start_row, total_lines, false)
    local seen_non_empty = 0
    for index = #lines, 1, -1 do
        local trimmed = vim.trim(lines[index] or "")
        if trimmed ~= "" then
            seen_non_empty = seen_non_empty + 1
            if trimmed:find("-- NORMAL --", 1, true) ~= nil or trimmed:find("-- INSERT --", 1, true) ~= nil then
                return false
            end
            if trimmed:find("-- VISUAL", 1, true) ~= nil then
                return true
            end
            if seen_non_empty >= STATUS_LOOKBACK_NON_EMPTY_LINES then
                break
            end
        end
    end
    return false
end

local function is_active_target(session, agent_state)
    return session ~= nil
        and not session.closing
        and session.agent == agent_state
        and terminal.has_live_agent(session)
end

local function send_terminal_bytes(agent_state, bytes, error_message)
    local is_sent, written = pcall(vim.fn.chansend, agent_state.job, bytes)
    if not is_sent or type(written) ~= "number" or written <= 0 then
        ava_review().error(error_message)
        return false
    end
    return true
end

local drain_next_dispatch

local function finish_dispatch(agent_state)
    agent_state.is_delivering = false
    drain_next_dispatch(agent_state)
end

local function complete_submitted_dispatch(agent_state, dispatch, on_submitted)
    terminal.scroll_to_bottom(agent_state)
    if type(on_submitted) == "function" then
        on_submitted(dispatch)
    end
    finish_dispatch(agent_state)
end

local function write_submit_and_finish(session, agent_state, dispatch, on_submitted)
    local active_config = ava_review().config
    local submit_bytes = M.get_submit_bytes_from_config(active_config, dispatch.profile, agent_state.kind)
    if #submit_bytes <= 1 then
        if not send_terminal_bytes(agent_state, submit_bytes, "could not submit prompt in the agent terminal") then
            return finish_dispatch(agent_state)
        end
        return complete_submitted_dispatch(agent_state, dispatch, on_submitted)
    end
    local chord_prefix = submit_bytes:sub(1, 1)
    local chord_suffix = submit_bytes:sub(2)
    if not send_terminal_bytes(agent_state, chord_prefix, "could not submit prompt in the agent terminal") then
        return finish_dispatch(agent_state)
    end
    vim.defer_fn(function()
        if not is_active_target(session, agent_state) then
            return finish_dispatch(agent_state)
        end
        if not send_terminal_bytes(agent_state, chord_suffix, "could not submit prompt in the agent terminal") then
            return finish_dispatch(agent_state)
        end
        complete_submitted_dispatch(agent_state, dispatch, on_submitted)
    end, M.get_chord_delay_ms(active_config))
end

local function paste_and_submit(session, agent_state, dispatch, on_submitted, should_submit)
    if not is_active_target(session, agent_state) then
        return finish_dispatch(agent_state)
    end
    local paste_bytes = M.build_bracketed_paste_from_prompt(dispatch.prompt)
    if not send_terminal_bytes(agent_state, paste_bytes, "could not write prompt to the agent terminal") then
        return finish_dispatch(agent_state)
    end
    if should_submit == false then
        return complete_submitted_dispatch(agent_state, dispatch, on_submitted)
    end
    local delay_ms = M.get_submit_delay_ms(ava_review().config, dispatch.profile, agent_state.kind)
    vim.defer_fn(function()
        if not is_active_target(session, agent_state) then
            return finish_dispatch(agent_state)
        end
        write_submit_and_finish(session, agent_state, dispatch, on_submitted)
    end, delay_ms)
end

local function deliver_entry(agent_state, entry)
    if not is_active_target(entry.session, agent_state) then
        return finish_dispatch(agent_state)
    end
    local should_submit = entry.submit ~= false
    local needs_visual_exit = agent_state.kind == "claude"
        and command.is_claude_vim_mode_enabled()
        and M.is_buffer_in_visual_mode(agent_state.buf)
    if not needs_visual_exit then
        return paste_and_submit(entry.session, agent_state, entry.dispatch, entry.on_submitted, should_submit)
    end
    if not send_terminal_bytes(agent_state, "\27", "could not exit visual mode in the agent terminal") then
        return finish_dispatch(agent_state)
    end
    vim.defer_fn(function()
        paste_and_submit(entry.session, agent_state, entry.dispatch, entry.on_submitted, should_submit)
    end, VISUAL_EXIT_DELAY_MS)
end

drain_next_dispatch = function(agent_state)
    if not agent_state or agent_state.exited or not agent_state.is_ready or agent_state.is_delivering then
        return
    end
    local queued = agent_state.pending_dispatches
    if type(queued) ~= "table" or #queued == 0 then
        return
    end
    local next_entry = table.remove(queued, 1)
    agent_state.is_delivering = true
    deliver_entry(agent_state, next_entry)
end

local function mark_ready_and_flush(agent_state, settle_ms)
    if agent_state.is_ready or agent_state.is_ready_scheduled or agent_state.exited then
        return
    end
    if settle_ms and settle_ms > 0 then
        agent_state.is_ready_scheduled = true
        vim.defer_fn(function()
            agent_state.is_ready_scheduled = false
            if not agent_state.exited and not agent_state.is_ready then
                agent_state.is_ready = true
                drain_next_dispatch(agent_state)
            end
        end, settle_ms)
    else
        agent_state.is_ready = true
        drain_next_dispatch(agent_state)
    end
end

--- Observes PTY `on_stdout` chunks for DECSET bracketed-paste enablement
--- (`\27[?2004h`), including sequences split across chunk boundaries, and flushes
--- queued warm dispatches once ready.
function M.on_stdout(agent_state, data)
    if
        not agent_state
        or agent_state.is_ready
        or agent_state.is_ready_scheduled
        or agent_state.exited
        or type(data) ~= "table"
    then
        return
    end
    local tail = type(agent_state.stdout_tail) == "string" and agent_state.stdout_tail or ""
    for _, chunk in ipairs(data) do
        if type(chunk) == "string" and chunk ~= "" then
            local combined = tail .. chunk
            if combined:find(BRACKETED_PASTE_ENABLE_SEQ, 1, true) ~= nil then
                agent_state.stdout_tail = ""
                local config = ava_review().config
                local settle_ms = (type(config.agent_ready_settle_ms) == "number" and config.agent_ready_settle_ms >= 0)
                    and config.agent_ready_settle_ms
                    or DEFAULT_READY_SETTLE_MS
                mark_ready_and_flush(agent_state, settle_ms)
                return
            end
            tail = combined:sub(-STDOUT_TAIL_MAX_BYTES)
        end
    end
    agent_state.stdout_tail = tail
end

--- Starts a bounded fallback readiness timer so CLIs or test fixtures that never
--- emit `\27[?2004h` still become ready and flush queued dispatches.
function M.start_ready_fallback_timer(session, agent_state, timeout_ms)
    local delay_ms = (type(timeout_ms) == "number" and timeout_ms >= 0) and timeout_ms or 2500
    vim.defer_fn(function()
        if not is_active_target(session, agent_state) or agent_state.is_ready or agent_state.is_ready_scheduled then
            return
        end
        mark_ready_and_flush(agent_state, 0)
    end, delay_ms)
end

--- Enqueues `dispatch` for serialized PTY delivery to `agent_state` once ready.
function M.enqueue_pty_dispatch(session, agent_state, dispatch, on_submitted)
    if not is_active_target(session, agent_state) then
        return
    end
    agent_state.pending_dispatches = agent_state.pending_dispatches or {}
    agent_state.pending_dispatches[#agent_state.pending_dispatches + 1] = {
        session = session,
        dispatch = dispatch,
        submit = true,
        on_submitted = on_submitted,
    }
    drain_next_dispatch(agent_state)
end

--- Enqueues `text` for bracketed-paste insertion into `agent_state` once ready,
--- serialized behind any in-flight dispatches without sending submit bytes.
function M.enqueue_pty_insert(session, agent_state, text, on_inserted)
    if not is_active_target(session, agent_state) or type(text) ~= "string" or text == "" then
        return
    end
    agent_state.pending_dispatches = agent_state.pending_dispatches or {}
    agent_state.pending_dispatches[#agent_state.pending_dispatches + 1] = {
        session = session,
        dispatch = { prompt = text },
        submit = false,
        on_submitted = on_inserted,
    }
    drain_next_dispatch(agent_state)
end

return M
