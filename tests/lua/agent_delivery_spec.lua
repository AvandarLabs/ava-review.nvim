-- Specs for readiness-gated warm PTY delivery, bracketed paste sanitization,
-- and Claude Vim-mode VISUAL-only ESC handling.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")

local ava_review = require("ava-review")
local agent = require("ava-review.agent")
local command = require("ava-review.agent.command")
local delivery = require("ava-review.agent.delivery")

local function create_fake_agent_state(buffer_lines, is_ready, kind)
    local terminal_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(terminal_buffer, 0, -1, false, buffer_lines)
    local agent_state = {
        buf = terminal_buffer,
        win = nil,
        job = 999,
        exited = false,
        kind = kind or "claude",
        is_ready = is_ready,
        pending_dispatches = {},
    }
    return { closing = false, agent = agent_state }, agent_state
end

local function with_delivery_stubs(is_vim_mode, callback)
    local writes = {}
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled
    vim.fn.chansend = function(job, bytes)
        writes[#writes + 1] = { job = job, bytes = bytes }
        return #bytes
    end
    command.is_claude_vim_mode_enabled = function()
        return is_vim_mode
    end
    local is_ok, callback_error = pcall(callback, writes)
    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
    if not is_ok then
        error(callback_error, 0)
    end
end

local function create_sample_dispatch(prompt, submit_delay_ms, submit_key)
    return {
        round = 1,
        kind = "send",
        threadIds = { "loc-1" },
        prompt = prompt or "Hello agent",
        profile = { submitKey = submit_key or "enter", submitDelayMs = submit_delay_ms or 20 },
    }
end

local function test_bracketed_paste_strips_esc_bytes_before_wrapping()
    local dirty_prompt = "Line 1 \27[201~injected\27[31m text"
    assert(
        delivery.build_bracketed_paste_from_prompt(dirty_prompt) == "\27[200~Line 1 [201~injected[31m text\27[201~",
        "strips raw ESC bytes before wrapping bracketed paste"
    )
end

local function test_submit_bytes_and_delays_honor_queue_config_and_provider_defaults()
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
    assert(agent.get_submit_bytes_from_config({}, { submitKey = "enter" }, "claude") == "\24\r", "ava-review.agent exposes get_submit_bytes_from_config")
    assert(delivery.get_submit_delay_ms({}, { submitDelayMs = 200 }, "claude") == 350, "claude enforces >= 350ms settle")
    assert(delivery.get_submit_delay_ms({}, { submitDelayMs = 200 }, "codex") == 200, "codex keeps 200ms")
    assert(delivery.get_submit_delay_ms({ agent_submit_delay_ms = 25 }, { submitDelayMs = 200 }, "claude") == 25, "config override wins")
end

local function test_is_buffer_in_visual_mode_matches_only_active_bottom_visual_indicator()
    local terminal_buffer = vim.api.nvim_create_buf(false, true)
    local tall_lines = { "prompt>", "-- VISUAL --" }
    for _ = 1, 50 do
        tall_lines[#tall_lines + 1] = ""
    end
    local cases = {
        { lines = { "prompt>", "", "-- VISUAL --", "" }, expected = true, label = "detects -- VISUAL -- near bottom" },
        { lines = { "prompt>", "-- VISUAL LINE --" }, expected = true, label = "detects -- VISUAL LINE -- near bottom" },
        { lines = { "prompt>", "-- NORMAL --" }, expected = false, label = "NORMAL mode is not visual" },
        { lines = { "prompt>", "-- INSERT --" }, expected = false, label = "INSERT mode is not visual" },
        { lines = { "-- VISUAL --", "l1", "l2", "l3", "l4", "l5", "l6", "-- NORMAL --" }, expected = false, label = "ignores old -- VISUAL -- far above bottom" },
        { lines = tall_lines, expected = true, label = "detects -- VISUAL -- above >30 trailing blank lines" },
        { lines = { "Diff mentions -- VISUAL -- in a comment", "prompt>", "-- NORMAL --" }, expected = false, label = "-- NORMAL -- below -- VISUAL -- short-circuits to false" },
        { lines = { "Diff mentions -- VISUAL -- in a comment", "-- INSERT --" }, expected = false, label = "-- INSERT -- below -- VISUAL -- short-circuits to false" },
    }
    for _, test_case in ipairs(cases) do
        vim.api.nvim_buf_set_lines(terminal_buffer, 0, -1, false, test_case.lines)
        assert(delivery.is_buffer_in_visual_mode(terminal_buffer) == test_case.expected, test_case.label)
    end
    vim.api.nvim_buf_delete(terminal_buffer, { force = true })
end

local function test_pty_dispatch_flushes_after_bracketed_paste_ready_sequence()
    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 20, agent_ready_settle_ms = 10, agent_chord_delay_ms = 10 })
        local submitted = {}
        local session, agent_state = create_fake_agent_state({ "> " }, false)
        delivery.enqueue_pty_dispatch(session, agent_state, create_sample_dispatch("Hello agent", 20), function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(#writes == 0, "does not write before PTY is ready")

        delivery.on_stdout(agent_state, { "booting...", "\27[?2004h> " })
        assert(vim.wait(1000, function() return #submitted == 1 end), "flushes after bracketed paste mode enabled")
        assert(#writes == 3, "wrote paste, Ctrl+X, and Enter as three separate writes: " .. vim.inspect(writes))
        assert(writes[1].bytes == "\27[200~Hello agent\27[201~", "first write is bracketed paste")
        assert(writes[2].bytes == "\24" and writes[3].bytes == "\r", "second and third writes are Ctrl+X and CR")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end)
end

local function test_pty_dispatch_flushes_after_split_chunk_ready_sequence()
    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 20, agent_ready_settle_ms = 10, agent_chord_delay_ms = 10 })
        local submitted = {}
        local split_session, split_state = create_fake_agent_state({ "> " }, false)
        delivery.enqueue_pty_dispatch(split_session, split_state, create_sample_dispatch("Hello agent", 20), function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        delivery.on_stdout(split_state, { "booting \27[?20" })
        assert(#writes == 0, "partial escape sequence does not trigger ready")
        delivery.on_stdout(split_state, { "04h> " })
        assert(vim.wait(1000, function() return #submitted == 1 end), "completed split-chunk sequence triggers ready")
        assert(#writes == 3 and writes[2].bytes == "\24" and writes[3].bytes == "\r", "split-chunk ready flushed paste and Ctrl+X Enter")
        vim.api.nvim_buf_delete(split_state.buf, { force = true })
    end)
end

local function test_pty_dispatch_serializes_arrivals_during_settle_window_in_fifo_order()
    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 35, agent_ready_settle_ms = 40, agent_chord_delay_ms = 15 })
        local submitted = {}
        local serial_session, serial_state = create_fake_agent_state({ "> " }, false)
        delivery.enqueue_pty_dispatch(serial_session, serial_state, create_sample_dispatch("First", 35), function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch.prompt
        end)
        delivery.on_stdout(serial_state, { "\27[?2004h" })
        assert(#writes == 0, "writes stay queued until mount-settle finishes")
        delivery.enqueue_pty_dispatch(serial_session, serial_state, create_sample_dispatch("Second", 35), function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch.prompt
        end)
        assert(vim.wait(1500, function() return #submitted == 2 end), "both serialized dispatches complete")
        assert(vim.deep_equal(submitted, { "First", "Second" }), "dispatches submitted in FIFO order: " .. vim.inspect(submitted))
        assert(#writes == 6, "six writes total (paste1, ^X, CR1, paste2, ^X, CR2): " .. vim.inspect(writes))
        assert(writes[1].bytes == "\27[200~First\27[201~" and writes[2].bytes == "\24" and writes[3].bytes == "\r", "first dispatch completes before second")
        assert(writes[4].bytes == "\27[200~Second\27[201~" and writes[5].bytes == "\24" and writes[6].bytes == "\r", "second dispatch writes in order")
        vim.api.nvim_buf_delete(serial_state.buf, { force = true })
    end)
end

local function test_pty_dispatch_flushes_when_fallback_readiness_timer_fires()
    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 20, agent_ready_settle_ms = 10, agent_chord_delay_ms = 10 })
        local submitted = {}
        local fallback_session, fallback_state = create_fake_agent_state({ "" }, false)
        delivery.start_ready_fallback_timer(fallback_session, fallback_state, 40)
        delivery.enqueue_pty_dispatch(fallback_session, fallback_state, create_sample_dispatch("Hello agent", 20), function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(#writes == 0, "queued before fallback timer fires")
        assert(vim.wait(1000, function() return #submitted == 1 end), "fallback timer flushes queued dispatch")
        assert(#writes == 3 and writes[2].bytes == "\24" and writes[3].bytes == "\r", "fallback flushed paste and Ctrl+X Enter")
        vim.api.nvim_buf_delete(fallback_state.buf, { force = true })
    end)
end

local function test_queue_toggle_switches_warm_claude_and_codex_submit_bytes()
    local cases = {
        { kind = "claude", should_queue_messages = false, submit_key = "enter", expected_submit = "\r" },
        { kind = "codex", should_queue_messages = false, submit_key = "tab", expected_submit = "\r" },
        { kind = "codex", should_queue_messages = true, submit_key = "tab", expected_submit = "\t" },
    }
    for _, test_case in ipairs(cases) do
        with_delivery_stubs(false, function(writes)
            local submitted = {}
            ava_review.setup({ agent_submit_delay_ms = 20, agent_chord_delay_ms = 10, agent_queue_messages = test_case.should_queue_messages })
            local session, agent_state = create_fake_agent_state({ "> " }, true, test_case.kind)
            delivery.enqueue_pty_dispatch(session, agent_state, create_sample_dispatch("Hello", 20, test_case.submit_key), function(done_dispatch)
                submitted[#submitted + 1] = done_dispatch
            end)
            assert(vim.wait(1000, function() return #submitted == 1 end), test_case.kind .. " dispatch submits")
            assert(#writes == 2 and writes[2].bytes == test_case.expected_submit, test_case.kind .. " writes expected submit byte")
            vim.api.nvim_buf_delete(agent_state.buf, { force = true })
        end)
    end
end

local function test_claude_vim_mode_sends_esc_only_from_visual_mode_before_paste()
    with_delivery_stubs(true, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 20, agent_chord_delay_ms = 10 })
        local dispatch = create_sample_dispatch("Normal mode send", 20)
        local submitted = {}
        local normal_session, normal_state = create_fake_agent_state({ "prompt>", "-- NORMAL --" }, true)
        delivery.enqueue_pty_dispatch(normal_session, normal_state, dispatch, function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(vim.wait(1000, function() return #submitted == 1 end), "normal mode submits")
        assert(#writes == 3 and writes[1].bytes == "\27[200~Normal mode send\27[201~" and writes[2].bytes == "\24" and writes[3].bytes == "\r", "normal mode writes paste, Ctrl+X, CR without ESC")
        vim.api.nvim_buf_delete(normal_state.buf, { force = true })
    end)

    with_delivery_stubs(true, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 20, agent_chord_delay_ms = 10 })
        local dispatch = create_sample_dispatch("Normal mode send", 20)
        local submitted = {}
        local visual_session, visual_state = create_fake_agent_state({ "prompt>", "-- VISUAL --" }, true)
        delivery.enqueue_pty_dispatch(visual_session, visual_state, dispatch, function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(vim.wait(1000, function() return #submitted == 1 end), "visual mode submits")
        assert(#writes == 4 and writes[1].bytes == "\27" and writes[2].bytes == "\27[200~Normal mode send\27[201~" and writes[3].bytes == "\24" and writes[4].bytes == "\r", "visual mode exits VISUAL with ESC before paste and chord")
        vim.api.nvim_buf_delete(visual_state.buf, { force = true })
    end)
end

local function test_pty_dispatch_skips_submit_and_callback_when_agent_exits_during_settle()
    with_delivery_stubs(true, function(writes)
        local submitted = {}
        ava_review.setup({ agent_submit_delay_ms = 80, agent_chord_delay_ms = 10 })
        local exit_session, exit_state = create_fake_agent_state({ "-- NORMAL --" }, true)
        delivery.enqueue_pty_dispatch(exit_session, exit_state, create_sample_dispatch("Normal mode send", 20), function(done_dispatch)
            submitted[#submitted + 1] = done_dispatch
        end)
        assert(#writes == 1, "paste written before exit")
        exit_state.exited = true
        vim.wait(140, function() return false end)
        assert(#writes == 1 and #submitted == 0, "exited agent skips submit and on_submitted")
        vim.api.nvim_buf_delete(exit_state.buf, { force = true })
    end)
end

local function test_mid_chord_exit_and_close_skip_trailing_cr()
    local original_chansend = vim.fn.chansend
    local original_vim_mode = command.is_claude_vim_mode_enabled
    command.is_claude_vim_mode_enabled = function() return false end

    local dispatch = create_sample_dispatch("First", 15)
    for _, abort_kind in ipairs({ "exited", "closing" }) do
        local writes, submitted = {}, {}
        ava_review.setup({ agent_submit_delay_ms = 15, agent_chord_delay_ms = 30 })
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
        assert(vim.wait(500, function() return #writes == 2 end), abort_kind .. " writes paste and chord prefix")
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
    ava_review.setup({ agent_submit_delay_ms = 15, agent_chord_delay_ms = 25 })
    local session, agent_state = create_fake_agent_state({ "> " }, true, "claude")
    local has_enqueued_second = false
    vim.fn.chansend = function(job, bytes)
        writes[#writes + 1] = { job = job, bytes = bytes }
        if bytes == "\24" and not has_enqueued_second then
            has_enqueued_second = true
            delivery.enqueue_pty_dispatch(session, agent_state, create_sample_dispatch("Second", 15), function(done_dispatch)
                submitted[#submitted + 1] = done_dispatch.prompt
            end)
        end
        return #bytes
    end
    delivery.enqueue_pty_dispatch(session, agent_state, create_sample_dispatch("First", 15), function(done_dispatch)
        submitted[#submitted + 1] = done_dispatch.prompt
    end)
    assert(vim.wait(1000, function() return #submitted == 2 end), "both dispatches complete after mid-chord arrival")
    assert(vim.deep_equal(submitted, { "First", "Second" }), "mid-chord arrival preserves FIFO order")
    assert(#writes == 6 and writes[3].bytes == "\r" and writes[4].bytes == "\27[200~Second\27[201~", "second paste waits until first CR finishes")
    vim.api.nvim_buf_delete(agent_state.buf, { force = true })

    vim.fn.chansend = original_chansend
    command.is_claude_vim_mode_enabled = original_vim_mode
end

local function test_pty_insert_waits_for_readiness_and_pastes_without_submitting()
    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_ready_settle_ms = 10 })
        local inserted = {}
        local session, agent_state = create_fake_agent_state({ "> " }, false)
        delivery.enqueue_pty_insert(session, agent_state, "[a.lua:1-3](/tmp/a.lua:1-3)\27[31m", function(payload)
            inserted[#inserted + 1] = payload
        end)
        assert(#writes == 0, "insert waits until PTY reports bracketed-paste readiness")

        delivery.on_stdout(agent_state, { "\27[?2004h> " })
        assert(vim.wait(1000, function() return #inserted == 1 end), "insert flushes once ready")
        vim.wait(60, function() return false end)
        assert(#writes == 1, "insert writes only bracketed paste with zero submit bytes: " .. vim.inspect(writes))
        assert(writes[1].bytes == "\27[200~[a.lua:1-3](/tmp/a.lua:1-3)[31m\27[201~", "insert sanitizes ESC and skips submit")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end)

    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_ready_settle_ms = 10 })
        local inserted = {}
        local fallback_session, fallback_state = create_fake_agent_state({ "" }, false)
        delivery.start_ready_fallback_timer(fallback_session, fallback_state, 35)
        delivery.enqueue_pty_insert(fallback_session, fallback_state, "[b.lua:5](/tmp/b.lua:5)", function(payload)
            inserted[#inserted + 1] = payload
        end)
        assert(#writes == 0, "insert stays queued until fallback timer fires")
        assert(vim.wait(1000, function() return #inserted == 1 end), "fallback timer flushes queued insert")
        assert(#writes == 1 and writes[1].bytes == "\27[200~[b.lua:5](/tmp/b.lua:5)\27[201~", "fallback insert writes no submit bytes")
        vim.api.nvim_buf_delete(fallback_state.buf, { force = true })
    end)
end

local function test_pty_insert_serializes_after_dispatch_exits_claude_visual_and_skips_inactive()
    with_delivery_stubs(false, function(writes)
        ava_review.setup({ agent_submit_delay_ms = 25, agent_chord_delay_ms = 15 })
        local events = {}
        local session, agent_state = create_fake_agent_state({ "> " }, true, "claude")
        delivery.enqueue_pty_dispatch(session, agent_state, create_sample_dispatch("First", 25), function()
            events[#events + 1] = "dispatch"
        end)
        delivery.enqueue_pty_insert(session, agent_state, " [a.lua:2](/tmp/a.lua:2)", function()
            events[#events + 1] = "insert"
        end)
        assert(vim.wait(1000, function() return #events == 2 end), "dispatch and insert both complete")
        vim.wait(60, function() return false end)
        assert(vim.deep_equal(events, { "dispatch", "insert" }), "insert runs after in-flight dispatch finishes")
        assert(#writes == 4, "dispatch writes 3 frames and insert writes 1 frame: " .. vim.inspect(writes))
        assert(writes[3].bytes == "\r" and writes[4].bytes == "\27[200~ [a.lua:2](/tmp/a.lua:2)\27[201~", "insert follows CR with no submit")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end)

    with_delivery_stubs(true, function(writes)
        local inserted = {}
        local visual_session, visual_state = create_fake_agent_state({ "prompt>", "-- VISUAL --" }, true, "claude")
        delivery.enqueue_pty_insert(visual_session, visual_state, "[v.lua:9](/tmp/v.lua:9)", function()
            inserted[#inserted + 1] = true
        end)
        assert(vim.wait(1000, function() return #inserted == 1 end), "claude visual mode insert finishes")
        vim.wait(60, function() return false end)
        assert(#writes == 2 and writes[1].bytes == "\27" and writes[2].bytes == "\27[200~[v.lua:9](/tmp/v.lua:9)\27[201~", "exits Claude VISUAL without submitting")
        vim.api.nvim_buf_delete(visual_state.buf, { force = true })
    end)

    with_delivery_stubs(false, function(writes)
        local called = 0
        local dead_session, dead_state = create_fake_agent_state({ "> " }, true)
        dead_state.exited = true
        delivery.enqueue_pty_insert(dead_session, dead_state, "[x.lua:1](/tmp/x.lua:1)", function()
            called = called + 1
        end)
        local closing_session, closing_state = create_fake_agent_state({ "> " }, true)
        closing_session.closing = true
        delivery.enqueue_pty_insert(closing_session, closing_state, "[y.lua:1](/tmp/y.lua:1)", function()
            called = called + 1
        end)
        assert(#writes == 0 and called == 0, "exited or closing targets skip insert")
        vim.api.nvim_buf_delete(dead_state.buf, { force = true })
        vim.api.nvim_buf_delete(closing_state.buf, { force = true })
    end)
end

test_bracketed_paste_strips_esc_bytes_before_wrapping()
test_submit_bytes_and_delays_honor_queue_config_and_provider_defaults()
test_is_buffer_in_visual_mode_matches_only_active_bottom_visual_indicator()
test_pty_dispatch_flushes_after_bracketed_paste_ready_sequence()
test_pty_dispatch_flushes_after_split_chunk_ready_sequence()
test_pty_dispatch_serializes_arrivals_during_settle_window_in_fifo_order()
test_pty_dispatch_flushes_when_fallback_readiness_timer_fires()
test_queue_toggle_switches_warm_claude_and_codex_submit_bytes()
test_claude_vim_mode_sends_esc_only_from_visual_mode_before_paste()
test_pty_dispatch_skips_submit_and_callback_when_agent_exits_during_settle()
test_mid_chord_exit_and_close_skip_trailing_cr()
test_mid_chord_arrival_preserves_fifo_serialization()
test_pty_insert_waits_for_readiness_and_pastes_without_submitting()
test_pty_insert_serializes_after_dispatch_exits_claude_visual_and_skips_inactive()

print("agent_delivery_spec: ok")
