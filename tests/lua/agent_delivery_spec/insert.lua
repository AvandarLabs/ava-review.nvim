-- Specs for non-submitting PTY insertion (`delivery.enqueue_pty_insert`).
local function test_pty_insert_waits_for_readiness_and_pastes_without_submitting(context)
    context.with_delivery_stubs(false, function(writes)
        context.ava_review.setup({ agent_ready_settle_ms = 10 })
        local inserted = {}
        local session, agent_state = context.create_fake_agent_state({ "> " }, false)
        context.delivery.enqueue_pty_insert(session, agent_state, "[a.lua:1-3](/tmp/a.lua:1-3)\27[31m", function(payload)
            inserted[#inserted + 1] = payload
        end)
        assert(#writes == 0, "insert waits until PTY reports bracketed-paste readiness")

        context.delivery.on_stdout(agent_state, { "\27[?2004h> " })
        assert(vim.wait(1000, function() return #inserted == 1 end), "insert flushes once ready")
        vim.wait(60, function() return false end)
        assert(#writes == 1, "insert writes only bracketed paste with zero submit bytes: " .. vim.inspect(writes))
        assert(writes[1].bytes == "\27[200~[a.lua:1-3](/tmp/a.lua:1-3)[31m\27[201~", "insert sanitizes ESC and skips submit")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end)

    context.with_delivery_stubs(false, function(writes)
        context.ava_review.setup({ agent_ready_settle_ms = 10 })
        local inserted = {}
        local fallback_session, fallback_state = context.create_fake_agent_state({ "" }, false)
        context.delivery.start_ready_fallback_timer(fallback_session, fallback_state, 35)
        context.delivery.enqueue_pty_insert(fallback_session, fallback_state, "[b.lua:5](/tmp/b.lua:5)", function(payload)
            inserted[#inserted + 1] = payload
        end)
        assert(#writes == 0, "insert stays queued until fallback timer fires")
        assert(vim.wait(1000, function() return #inserted == 1 end), "fallback timer flushes queued insert")
        assert(#writes == 1 and writes[1].bytes == "\27[200~[b.lua:5](/tmp/b.lua:5)\27[201~", "fallback insert writes no submit bytes")
        vim.api.nvim_buf_delete(fallback_state.buf, { force = true })
    end)
end

local function test_pty_insert_serializes_fifo_behind_in_flight_dispatch_without_submitting(context)
    context.with_delivery_stubs(false, function(writes)
        context.ava_review.setup({ agent_submit_delay_ms = 25, agent_chord_delay_ms = 15 })
        local events = {}
        local session, agent_state = context.create_fake_agent_state({ "> " }, true, "claude")
        context.delivery.enqueue_pty_dispatch(session, agent_state, context.create_sample_dispatch("First", 25), function()
            events[#events + 1] = "dispatch"
        end)
        context.delivery.enqueue_pty_insert(session, agent_state, " [a.lua:2](/tmp/a.lua:2)", function()
            events[#events + 1] = "insert"
        end)
        assert(vim.wait(1000, function() return #events == 2 end), "dispatch and insert both complete")
        vim.wait(60, function() return false end)
        assert(vim.deep_equal(events, { "dispatch", "insert" }), "insert runs after in-flight dispatch finishes")
        assert(#writes == 4, "dispatch writes 3 frames and insert writes 1 frame: " .. vim.inspect(writes))
        assert(writes[3].bytes == "\r" and writes[4].bytes == "\27[200~ [a.lua:2](/tmp/a.lua:2)\27[201~", "insert follows CR with no submit")
        vim.api.nvim_buf_delete(agent_state.buf, { force = true })
    end)
end

local function test_pty_insert_exits_claude_visual_mode_and_skips_inactive_targets(context)
    context.with_delivery_stubs(true, function(writes)
        local inserted = {}
        local visual_session, visual_state = context.create_fake_agent_state({ "prompt>", "-- VISUAL --" }, true, "claude")
        context.delivery.enqueue_pty_insert(visual_session, visual_state, "[v.lua:9](/tmp/v.lua:9)", function()
            inserted[#inserted + 1] = true
        end)
        assert(vim.wait(1000, function() return #inserted == 1 end), "claude visual mode insert finishes")
        vim.wait(60, function() return false end)
        assert(#writes == 2 and writes[1].bytes == "\27" and writes[2].bytes == "\27[200~[v.lua:9](/tmp/v.lua:9)\27[201~", "exits Claude VISUAL without submitting")
        vim.api.nvim_buf_delete(visual_state.buf, { force = true })
    end)

    context.with_delivery_stubs(false, function(writes)
        local invocation_count = 0
        local dead_session, dead_state = context.create_fake_agent_state({ "> " }, true)
        dead_state.exited = true
        context.delivery.enqueue_pty_insert(dead_session, dead_state, "[x.lua:1](/tmp/x.lua:1)", function()
            invocation_count = invocation_count + 1
        end)
        local closing_session, closing_state = context.create_fake_agent_state({ "> " }, true)
        closing_session.closing = true
        context.delivery.enqueue_pty_insert(closing_session, closing_state, "[y.lua:1](/tmp/y.lua:1)", function()
            invocation_count = invocation_count + 1
        end)
        assert(#writes == 0 and invocation_count == 0, "exited or closing targets skip insert")
        vim.api.nvim_buf_delete(dead_state.buf, { force = true })
        vim.api.nvim_buf_delete(closing_state.buf, { force = true })
    end)
end

return function(context)
    test_pty_insert_waits_for_readiness_and_pastes_without_submitting(context)
    test_pty_insert_serializes_fifo_behind_in_flight_dispatch_without_submitting(context)
    test_pty_insert_exits_claude_visual_mode_and_skips_inactive_targets(context)
end
