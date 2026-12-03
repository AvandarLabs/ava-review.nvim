-- Specs for readiness-gated warm PTY delivery, bracketed paste sanitization,
-- and Claude Vim-mode VISUAL-only ESC handling.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")

local jpr = require("jpr")
local agent = require("jpr.agent")
local command = require("jpr.agent.command")
local delivery = require("jpr.agent.delivery")

local function test_paste_submit_sequence_wraps_bracketed_paste_and_detects_visual_mode()
    local dirty = "Line 1 \27[201~injected\27[31m text"
    assert(
        delivery.build_bracketed_paste_from_prompt(dirty) == "\27[200~Line 1 [201~injected[31m text\27[201~",
        "strips raw ESC bytes before wrapping bracketed paste"
    )
    assert(delivery.profile_to_submit_bytes({ submitKey = "tab" }) == "\t", "tab submit byte")
    assert(delivery.profile_to_submit_bytes({ submitKey = "enter" }) == "\r", "enter submit byte")
    assert(delivery.profile_to_submit_bytes(nil) == "\r", "default enter submit byte")

    assert(delivery.get_submit_bytes_from_config({}, { submitKey = "enter" }, "claude") == "\24\r", "claude defaults to Ctrl+X Enter")
    assert(delivery.get_submit_bytes_from_config({ agent_queue_messages = true }, { submitKey = "enter" }, "claude") == "\24\r", "claude true uses Ctrl+X Enter")
    assert(delivery.get_submit_bytes_from_config({ agent_queue_messages = false }, { submitKey = "enter" }, "claude") == "\r", "claude false uses Enter")
    assert(delivery.get_submit_bytes_from_config({}, { submitKey = "tab" }, "codex") == "\t", "codex defaults to Tab")
    assert(delivery.get_submit_bytes_from_config({ agent_queue_messages = true }, { submitKey = "enter" }, "codex") == "\t", "codex true uses Tab")
    assert(delivery.get_submit_bytes_from_config({ agent_queue_messages = false }, { submitKey = "tab" }, "codex") == "\r", "codex false uses Enter")
    assert(delivery.get_submit_bytes_from_config({ agent_queue_messages = true }, { submitKey = "tab" }, "other") == "\t", "unknown kind falls back to profile")
    assert(delivery.get_submit_bytes_from_config({ agent_queue_messages = true }, { submitKey = "tab" }, "claude") == "\24\r", "live claude terminal overrides mismatched tab profile")
    assert(delivery.get_chord_delay_ms({}) == 50, "default chord delay is 50ms")
    assert(delivery.get_chord_delay_ms({ agent_chord_delay_ms = 10 }) == 10, "chord delay override wins")
    assert(agent.get_submit_bytes_from_config({}, { submitKey = "enter" }, "claude") == "\24\r", "jpr.agent exposes get_submit_bytes_from_config")

    assert(delivery.get_submit_delay_ms({}, { submitDelayMs = 200 }, "claude") == 350, "claude enforces >= 350ms settle")
    assert(delivery.get_submit_delay_ms({}, { submitDelayMs = 200 }, "codex") == 200, "codex keeps 200ms")
    assert(delivery.get_submit_delay_ms({ agent_submit_delay_ms = 25 }, { submitDelayMs = 200 }, "claude") == 25, "config override wins")

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "prompt>", "", "-- VISUAL --", "" })
    assert(delivery.is_buffer_in_visual_mode(buf) == true, "detects -- VISUAL -- near bottom")

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "prompt>", "-- VISUAL LINE --" })
    assert(delivery.is_buffer_in_visual_mode(buf) == true, "detects -- VISUAL LINE -- near bottom")

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "prompt>", "-- NORMAL --" })
    assert(delivery.is_buffer_in_visual_mode(buf) == false, "NORMAL mode is not visual")

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "prompt>", "-- INSERT --" })
    assert(delivery.is_buffer_in_visual_mode(buf) == false, "INSERT mode is not visual")

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        "-- VISUAL --",
        "line 1",
        "line 2",
        "line 3",
        "line 4",
        "line 5",
        "line 6",
        "-- NORMAL --",
    })
    assert(delivery.is_buffer_in_visual_mode(buf) == false, "ignores old -- VISUAL -- far above bottom")

    -- Tall terminal with > 30 trailing blank lines below -- VISUAL -- still detects Visual mode.
    local tall_lines = { "prompt>", "-- VISUAL --" }
    for _ = 1, 50 do
        tall_lines[#tall_lines + 1] = ""
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, tall_lines)
    assert(delivery.is_buffer_in_visual_mode(buf) == true, "detects -- VISUAL -- above >30 trailing blank lines")

    -- Output mentioning -- VISUAL -- within 6 lines above -- NORMAL -- must NOT trigger Visual mode.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        "Diff mentions -- VISUAL -- in a comment",
        "prompt>",
        "-- NORMAL --",
    })
    assert(delivery.is_buffer_in_visual_mode(buf) == false, "-- NORMAL -- below -- VISUAL -- short-circuits to false")

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        "Diff mentions -- VISUAL -- in a comment",
        "-- INSERT --",
    })
    assert(delivery.is_buffer_in_visual_mode(buf) == false, "-- INSERT -- below -- VISUAL -- short-circuits to false")
    vim.api.nvim_buf_delete(buf, { force = true })
end

local function create_fake_agent_state(buf_lines, is_ready, kind)
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, buf_lines)
    local agent_state = {
        buf = buf,
        win = nil,
        job = 999,
        exited = false,
        kind = kind or "claude",
        is_ready = is_ready,
        pending_dispatches = {},
    }
    local session = { closing = false, agent = agent_state }
    return session, agent_state
end

local function test_pty_dispatch_waits_for_readiness_or_flushes_on_fallback_timer()
    local writes = {}
    local submitted = {}
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled

    vim.fn.chansend = function(job, bytes)
        writes[#writes + 1] = { job = job, bytes = bytes }
        return #bytes
    end
    command.is_claude_vim_mode_enabled = function()
        return false
    end

    jpr.setup({ agent_submit_delay_ms = 20, agent_ready_settle_ms = 10, agent_chord_delay_ms = 10 })

    -- 1. Queues while not ready, flushes once \27[?2004h arrives on on_stdout.
    local session, agent_state = create_fake_agent_state({ "> " }, false)
    local dispatch = {
        round = 1,
        kind = "send",
        threadIds = { "loc-1" },
        prompt = "Hello agent",
        profile = { submitKey = "enter", submitDelayMs = 20 },
    }
    delivery.enqueue_pty_dispatch(session, agent_state, dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch
    end)
    assert(#writes == 0, "does not write before PTY is ready")

    delivery.on_stdout(agent_state, { "booting...", "\27[?2004h> " })
    assert(vim.wait(1000, function() return #submitted == 1 end), "flushes after bracketed paste mode enabled")
    assert(#writes == 3, "wrote paste, Ctrl+X, and Enter as three separate writes: " .. vim.inspect(writes))
    assert(writes[1].bytes == "\27[200~Hello agent\27[201~", "first write is bracketed paste")
    assert(writes[2].bytes == "\24", "second write is Ctrl+X chord prefix")
    assert(writes[3].bytes == "\r", "third write is CR")
    vim.api.nvim_buf_delete(agent_state.buf, { force = true })

    -- 2. Split-chunk \27[?2004h across two on_stdout callbacks still triggers readiness.
    writes, submitted = {}, {}
    local split_session, split_state = create_fake_agent_state({ "> " }, false)
    delivery.enqueue_pty_dispatch(split_session, split_state, dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch
    end)
    delivery.on_stdout(split_state, { "booting \27[?20" })
    assert(#writes == 0 and split_state.is_ready == false, "partial escape sequence does not trigger ready")
    delivery.on_stdout(split_state, { "04h> " })
    assert(vim.wait(1000, function() return #submitted == 1 end), "completed split-chunk sequence triggers ready")
    assert(#writes == 3 and writes[2].bytes == "\24" and writes[3].bytes == "\r", "split-chunk ready flushed paste and Ctrl+X Enter")
    vim.api.nvim_buf_delete(split_state.buf, { force = true })

    -- 3. Back-to-back warm dispatches and arrivals during settle window serialize strictly (no byte interleaving).
    writes, submitted = {}, {}
    jpr.setup({ agent_submit_delay_ms = 35, agent_ready_settle_ms = 40, agent_chord_delay_ms = 15 })
    local serial_session, serial_state = create_fake_agent_state({ "> " }, false)
    local first_dispatch = { round = 1, kind = "send", threadIds = { "loc-1" }, prompt = "First", profile = { submitKey = "enter", submitDelayMs = 35 } }
    local second_dispatch = { round = 2, kind = "send", threadIds = { "loc-2" }, prompt = "Second", profile = { submitKey = "enter", submitDelayMs = 35 } }
    delivery.enqueue_pty_dispatch(serial_session, serial_state, first_dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch.prompt
    end)
    delivery.on_stdout(serial_state, { "\27[?2004h" })
    -- Second dispatch arrives during the 40ms settle window before first starts: must queue in order behind first.
    assert(serial_state.is_ready == false, "is_ready remains false until mount-settle finishes")
    delivery.enqueue_pty_dispatch(serial_session, serial_state, second_dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch.prompt
    end)
    assert(vim.wait(1500, function() return #submitted == 2 end), "both serialized dispatches complete")
    assert(vim.deep_equal(submitted, { "First", "Second" }), "dispatches submitted in FIFO order: " .. vim.inspect(submitted))
    assert(#writes == 6, "six writes total (paste1, ^X, CR1, paste2, ^X, CR2): " .. vim.inspect(writes))
    assert(writes[1].bytes == "\27[200~First\27[201~", "write 1 is first paste")
    assert(writes[2].bytes == "\24", "write 2 is first Ctrl+X")
    assert(writes[3].bytes == "\r", "write 3 is first CR (before second paste)")
    assert(writes[4].bytes == "\27[200~Second\27[201~", "write 4 is second paste")
    assert(writes[5].bytes == "\24", "write 5 is second Ctrl+X")
    assert(writes[6].bytes == "\r", "write 6 is second CR")
    vim.api.nvim_buf_delete(serial_state.buf, { force = true })
    jpr.setup({ agent_submit_delay_ms = 20, agent_ready_settle_ms = 10, agent_chord_delay_ms = 10 })

    -- 4. Fallback readiness timer flushes even when \27[?2004h never arrives.
    writes, submitted = {}, {}
    local fallback_session, fallback_state = create_fake_agent_state({ "" }, false)
    delivery.start_ready_fallback_timer(fallback_session, fallback_state, 40)
    delivery.enqueue_pty_dispatch(fallback_session, fallback_state, dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch
    end)
    assert(#writes == 0, "queued before fallback timer fires")
    assert(vim.wait(1000, function() return #submitted == 1 end), "fallback timer flushes queued dispatch")
    assert(#writes == 3 and writes[2].bytes == "\24" and writes[3].bytes == "\r", "fallback flushed paste and Ctrl+X Enter")
    vim.api.nvim_buf_delete(fallback_state.buf, { force = true })

    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
end

local function test_queue_toggle_switches_warm_claude_and_codex_submit_bytes()
    local writes, submitted = {}, {}
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled
    vim.fn.chansend = function(job, bytes)
        writes[#writes + 1] = { job = job, bytes = bytes }
        return #bytes
    end
    command.is_claude_vim_mode_enabled = function() return false end

    local cases = {
        { kind = "claude", queue = false, submit_key = "enter", expected_submit = "\r" },
        { kind = "codex", queue = false, submit_key = "tab", expected_submit = "\r" },
        { kind = "codex", queue = true, submit_key = "tab", expected_submit = "\t" },
    }
    for _, test_case in ipairs(cases) do
        writes, submitted = {}, {}
        jpr.setup({ agent_submit_delay_ms = 20, agent_chord_delay_ms = 10, agent_queue_messages = test_case.queue })
        local session, agent_state = create_fake_agent_state({ "> " }, true, test_case.kind)
        local dispatch = { round = 1, kind = "send", threadIds = { "loc-1" }, prompt = "Hello", profile = { submitKey = test_case.submit_key, submitDelayMs = 20 } }
        delivery.enqueue_pty_dispatch(session, agent_state, dispatch, function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(vim.wait(1000, function() return #submitted == 1 end), test_case.kind .. " dispatch submits")
        assert(#writes == 2 and writes[2].bytes == test_case.expected_submit, test_case.kind .. " writes expected submit byte")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end

    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
end

local function test_vim_mode_switches_to_insert_before_paste_and_aborts_on_exit()
    local writes = {}
    local submitted = {}
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled

    vim.fn.chansend = function(job, bytes)
        writes[#writes + 1] = { job = job, bytes = bytes }
        return #bytes
    end
    command.is_claude_vim_mode_enabled = function()
        return true
    end
    jpr.setup({ agent_submit_delay_ms = 20, agent_chord_delay_ms = 10 })

    -- 1. Vim mode in NORMAL: NEVER sends ESC, only paste + Ctrl+X + CR.
    local normal_session, normal_state = create_fake_agent_state({ "prompt>", "-- NORMAL --" }, true)
    local dispatch = {
        round = 2,
        kind = "send",
        threadIds = { "loc-1" },
        prompt = "Normal mode send",
        profile = { submitKey = "enter", submitDelayMs = 20 },
    }
    delivery.enqueue_pty_dispatch(normal_session, normal_state, dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch
    end)
    assert(vim.wait(1000, function() return #submitted == 1 end), "normal mode submits")
    assert(#writes == 3, "normal mode writes paste, Ctrl+X, CR (no ESC): " .. vim.inspect(writes))
    assert(writes[1].bytes == "\27[200~Normal mode send\27[201~", "normal paste")
    assert(writes[2].bytes == "\24", "normal Ctrl+X")
    assert(writes[3].bytes == "\r", "normal CR")
    vim.api.nvim_buf_delete(normal_state.buf, { force = true })

    -- 2. Vim mode in VISUAL: sends ESC first, then paste, then Ctrl+X, then CR.
    writes, submitted = {}, {}
    local visual_session, visual_state = create_fake_agent_state({ "prompt>", "-- VISUAL --" }, true)
    delivery.enqueue_pty_dispatch(visual_session, visual_state, dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch
    end)
    assert(vim.wait(1000, function() return #submitted == 1 end), "visual mode submits")
    assert(#writes == 4, "visual mode writes ESC, paste, Ctrl+X, CR: " .. vim.inspect(writes))
    assert(writes[1].bytes == "\27", "first write exits VISUAL mode")
    assert(writes[2].bytes == "\27[200~Normal mode send\27[201~", "second write is paste")
    assert(writes[3].bytes == "\24", "third write is Ctrl+X")
    assert(writes[4].bytes == "\r", "fourth write is CR")
    vim.api.nvim_buf_delete(visual_state.buf, { force = true })

    -- 3. Exit guard during settle delay skips submit and callback.
    writes, submitted = {}, {}
    jpr.setup({ agent_submit_delay_ms = 80, agent_chord_delay_ms = 10 })
    local exit_session, exit_state = create_fake_agent_state({ "-- NORMAL --" }, true)
    delivery.enqueue_pty_dispatch(exit_session, exit_state, dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch
    end)
    assert(#writes == 1, "paste written before exit")
    exit_state.exited = true
    vim.wait(140, function() return false end)
    assert(#writes == 1 and #submitted == 0, "exited agent skips submit and on_submitted")
    assert(exit_state.is_delivering == false, "exited agent releases is_delivering")
    vim.api.nvim_buf_delete(exit_state.buf, { force = true })

    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
end

local function test_mid_chord_exit_and_close_skip_trailing_cr()
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled
    command.is_claude_vim_mode_enabled = function() return false end

    local dispatch = { round = 1, kind = "send", threadIds = { "loc-1" }, prompt = "First", profile = { submitKey = "enter", submitDelayMs = 15 } }
    for _, abort_kind in ipairs({ "exited", "closing" }) do
        local writes, submitted = {}, {}
        jpr.setup({ agent_submit_delay_ms = 15, agent_chord_delay_ms = 30 })
        local session, agent_state = create_fake_agent_state({ "> " }, true, "claude")
        vim.fn.chansend = function(job, bytes)
            writes[#writes + 1] = { job = job, bytes = bytes }
            if bytes == "\24" then
                if abort_kind == "exited" then agent_state.exited = true else session.closing = true end
            end
            return #bytes
        end
        delivery.enqueue_pty_dispatch(session, agent_state, dispatch, function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(vim.wait(500, function() return #writes == 2 and agent_state.is_delivering == false end), abort_kind .. " releases lock")
        vim.wait(50, function() return false end)
        assert(#writes == 2 and writes[2].bytes == "\24" and #submitted == 0, abort_kind .. " skips trailing CR and callback")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end

    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
end

local function test_mid_chord_arrival_preserves_fifo_serialization()
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled
    command.is_claude_vim_mode_enabled = function() return false end

    local writes, submitted = {}, {}
    jpr.setup({ agent_submit_delay_ms = 15, agent_chord_delay_ms = 25 })
    local session, agent_state = create_fake_agent_state({ "> " }, true, "claude")
    local first_dispatch = { round = 1, kind = "send", threadIds = { "loc-1" }, prompt = "First", profile = { submitKey = "enter", submitDelayMs = 15 } }
    local second_dispatch = { round = 2, kind = "send", threadIds = { "loc-2" }, prompt = "Second", profile = { submitKey = "enter", submitDelayMs = 15 } }
    local enqueued_second = false
    vim.fn.chansend = function(job, bytes)
        writes[#writes + 1] = { job = job, bytes = bytes }
        if bytes == "\24" and not enqueued_second then
            enqueued_second = true
            delivery.enqueue_pty_dispatch(session, agent_state, second_dispatch, function(done_dispatch)
                submitted[#submitted + 1] = done_dispatch.prompt
            end)
        end
        return #bytes
    end
    delivery.enqueue_pty_dispatch(session, agent_state, first_dispatch, function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch.prompt
    end)
    assert(vim.wait(1000, function() return #submitted == 2 end), "both dispatches complete after mid-chord arrival")
    assert(vim.deep_equal(submitted, { "First", "Second" }), "mid-chord arrival preserves FIFO order")
    assert(#writes == 6 and writes[3].bytes == "\r" and writes[4].bytes == "\27[200~Second\27[201~", "second paste waits until first CR finishes")
    vim.api.nvim_buf_delete(agent_state.buf, { force = true })

    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
end

test_paste_submit_sequence_wraps_bracketed_paste_and_detects_visual_mode()
test_pty_dispatch_waits_for_readiness_or_flushes_on_fallback_timer()
test_queue_toggle_switches_warm_claude_and_codex_submit_bytes()
test_vim_mode_switches_to_insert_before_paste_and_aborts_on_exit()
test_mid_chord_exit_and_close_skip_trailing_cr()
test_mid_chord_arrival_preserves_fifo_serialization()

print("agent_delivery_spec: ok")
