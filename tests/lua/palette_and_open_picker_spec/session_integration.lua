-- Agent provider switching, view mode redraws, and `list_open_prs` CLI error path specs.
local function test_live_agent_skips_provider_step_from_palette(context)
    local ava_review, agent, session, wizard = context.ava_review, context.agent, context.session, context.wizard
    local tab = vim.api.nvim_get_current_tabpage()
    local current_window = vim.api.nvim_get_current_win()
    local live_buffer = vim.api.nvim_create_buf(false, true)
    local agent_calls = {}

    local is_ok, call_error = pcall(context.with_tab_session, {
        number = 42,
        repo = "octo/widgets",
        tab = tab,
        agent = { win = current_window, buf = live_buffer, job = 99, exited = false, kind = "claude" },
    }, function()
        context.with_stubbed_session_methods({
            agent_current = function(provider)
                agent_calls[#agent_calls + 1] = { provider = provider }
            end,
        }, function()
            assert(agent.is_open(session.by_tab[tab]) == true, "agent.is_open detects open window")
            ava_review.command({})
            context.select_palette_command("agent")
            assert(not wizard.is_open() and #agent_calls == 1 and agent_calls[1].provider == nil, "open agent skips stepper")

            session.by_tab[tab].agent.win = nil
            assert(agent.is_open(session.by_tab[tab]) == false and agent.has_live_agent(session.by_tab[tab]) == true)
            ava_review.command({})
            context.select_palette_command("agent")
            assert(not wizard.is_open() and #agent_calls == 2 and agent_calls[2].provider == nil, "hidden live agent skips stepper")
        end)
    end)
    pcall(vim.api.nvim_buf_delete, live_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function test_live_standalone_agent_skips_provider_step_from_palette(context)
    local ava_review, wizard = context.ava_review, context.wizard
    local standalone = require("ava-review.agent.standalone")
    local tab = vim.api.nvim_get_current_tabpage()
    local live_buffer = vim.api.nvim_create_buf(false, true)
    local agent_calls = {}

    standalone.by_tab[tab] = {
        tab = tab,
        worktree = vim.fn.getcwd(),
        is_standalone = true,
        agent = { win = nil, buf = live_buffer, job = 88, exited = false, kind = "claude" },
    }
    local is_ok, call_error = pcall(context.with_stubbed_session_methods, {
        agent_current = function(provider)
            agent_calls[#agent_calls + 1] = { provider = provider }
        end,
    }, function()
        ava_review.command({})
        context.select_palette_command("agent")
        assert(not wizard.is_open() and #agent_calls == 1 and agent_calls[1].provider == nil, "live standalone agent skips provider stepper")
    end)
    standalone.by_tab[tab] = nil
    pcall(vim.api.nvim_buf_delete, live_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function test_agent_toggle_launches_explicit_provider_when_idle(context)
    local launched_params = nil
    local fake_session = { number = 7, tab = vim.api.nvim_get_current_tabpage() }
    context.with_stubbed_session_methods({
        request = function(_session, method, params)
            if method == "prepareAgentLaunch" then
                launched_params = params
            end
        end,
    }, function()
        context.ava_review.setup({ agent = "claude" })
        context.agent.toggle(fake_session, "codex")
        assert(launched_params ~= nil and launched_params.agent == "codex", "agent.toggle launches explicit provider")
    end)
end

local function test_agent_toggle_reopens_hidden_agent_silently_for_same_provider(context)
    local fake_session = { number = 7, tab = vim.api.nvim_get_current_tabpage() }
    local live_buffer = vim.api.nvim_create_buf(false, true)
    fake_session.agent = { buf = live_buffer, win = nil, job = 42, exited = false, kind = "claude" }
    local is_ok, call_error = pcall(context.with_stubbed_session_methods, {}, function()
        context.clear_notifications()
        context.agent.toggle(fake_session, "claude")
        assert(context.agent.is_open(fake_session) == true, "same explicit provider reopens hidden live agent")
        assert(not context.has_notification("already running", vim.log.levels.INFO), "same provider emits no notice")
    end)
    if fake_session.agent and fake_session.agent.win and vim.api.nvim_win_is_valid(fake_session.agent.win) then
        pcall(vim.api.nvim_win_close, fake_session.agent.win, true)
    end
    pcall(vim.api.nvim_buf_delete, live_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function test_agent_toggle_keeps_running_agent_open_and_emits_info_on_provider_mismatch(context)
    local fake_session = { number = 7, tab = vim.api.nvim_get_current_tabpage() }
    local live_buffer = vim.api.nvim_create_buf(false, true)
    fake_session.agent = { buf = live_buffer, win = nil, job = 42, exited = false, kind = "claude" }
    local is_ok, call_error = pcall(context.with_stubbed_session_methods, {}, function()
        context.agent.toggle(fake_session, "claude")
        context.clear_notifications()
        context.agent.toggle(fake_session, "codex")
        assert(context.agent.is_open(fake_session) == true, "different explicit provider keeps running agent open")
        assert(context.has_notification("already running claude; close it before switching to codex", vim.log.levels.INFO))
    end)
    if fake_session.agent and fake_session.agent.win and vim.api.nvim_win_is_valid(fake_session.agent.win) then
        pcall(vim.api.nvim_win_close, fake_session.agent.win, true)
    end
    pcall(vim.api.nvim_buf_delete, live_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function test_real_session_set_view_mode_updates_mode_and_redraws(context)
    local session, view_mode = context.session, context.view_mode
    context.with_temp_view_mode("unified", function()
        local tab = vim.api.nvim_get_current_tabpage()
        local original_diff, original_stream = package.loaded["ava-review.views.diff"], package.loaded["ava-review.views.stream"]
        local diff_redraws, stream_refreshes = 0, 0
        package.loaded["ava-review.views.diff"] = { redraw_all = function() diff_redraws = diff_redraws + 1 end }
        package.loaded["ava-review.views.stream"] = { refresh = function() stream_refreshes = stream_refreshes + 1 end }

        local is_ok, call_error = pcall(context.with_tab_session, { number = 7, tab = tab, client = {}, is_read_only = false }, function()
            context.clear_notifications()
            session.set_view_mode("split")
            assert(view_mode.get() == "split" and diff_redraws == 1 and stream_refreshes == 1)
            assert(context.has_notification("split view", vim.log.levels.INFO))

            context.clear_notifications()
            session.set_view_mode("unified")
            assert(view_mode.get() == "unified" and diff_redraws == 2 and stream_refreshes == 2)
            assert(context.has_notification("unified view", vim.log.levels.INFO))

            context.clear_notifications()
            session.set_view_mode("invalid")
            assert(view_mode.get() == "unified" and diff_redraws == 2)
            assert(context.has_notification("invalid diff view", vim.log.levels.ERROR))
        end)
        package.loaded["ava-review.views.diff"], package.loaded["ava-review.views.stream"] = original_diff, original_stream
        if not is_ok then
            error(call_error, 0)
        end
    end)
end

local function collect_list_open_prs_error(context, binary_path)
    local received_error = nil
    context.ava_review.setup({ binary = binary_path })
    context.session.list_open_prs(function()
        error("expected list_open_prs to fail for " .. tostring(binary_path))
    end, function(error_message)
        received_error = error_message
    end)
    assert(vim.wait(3000, function()
        return received_error ~= nil
    end), "expected on_error callback to fire")
    context.ava_review.setup({})
    return received_error
end

local function test_list_open_prs_reports_build_hint_sanitizes_stderr_and_rejects_invalid_json(context)
    local missing_error = collect_list_open_prs_error(context, vim.fn.tempname() .. "/missing-ava-review")
    assert(missing_error:find(":Lazy build ava-review.nvim", 1, true) ~= nil, missing_error)

    local failing_binary = context.write_executable_script({
        "#!/bin/sh",
        "printf 'gh auth required\\007\\nsecond line\\n' >&2",
        "exit 1",
    })
    assert(collect_list_open_prs_error(context, failing_binary) == "gh auth required second line")

    local malformed_binary = context.write_executable_script({ "#!/bin/sh", "printf '{not-json\\n'", "exit 0" })
    assert(collect_list_open_prs_error(context, malformed_binary):find("failed to parse open pull requests", 1, true) ~= nil)

    local object_binary = context.write_executable_script({ "#!/bin/sh", "printf '{}\\n'", "exit 0" })
    assert(collect_list_open_prs_error(context, object_binary):find("failed to parse open pull requests", 1, true) ~= nil)
end

return function(context)
    test_live_agent_skips_provider_step_from_palette(context)
    test_live_standalone_agent_skips_provider_step_from_palette(context)
    test_agent_toggle_launches_explicit_provider_when_idle(context)
    test_agent_toggle_reopens_hidden_agent_silently_for_same_provider(context)
    test_agent_toggle_keeps_running_agent_open_and_emits_info_on_provider_mismatch(context)
    test_real_session_set_view_mode_updates_mode_and_redraws(context)
    test_list_open_prs_reports_build_hint_sanitizes_stderr_and_rejects_invalid_json(context)
end
