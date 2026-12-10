-- Lifecycle specs for per-tab standalone coding-agent panels: clean env,
-- review isolation, hide-without-quitting, :tcd respawn, and breakout tabs.
local function test_standalone_toggle_launches_clean_env_and_isolates_review_session(context)
    local harness = context.harness
    local directory_one = harness.create_temp_directory()
    vim.cmd("tabnew")
    local tab_one = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(directory_one))

    vim.env.AVA_REVIEW_SOCKET = "/tmp/leaked.sock"
    vim.env.AVA_REVIEW_PR = "999"
    vim.env.AVA_REVIEW_DIR = "/tmp/leaked-dir"
    vim.env.AVA_REVIEW_COMPARISON = "main..HEAD"

    context.agent.toggle_or_insert()
    local host = context.standalone.by_tab[tab_one]
    assert(host ~= nil and host.is_standalone == true, "standalone host created for tab")
    assert(context.agent.has_live_agent(host) and context.agent.is_open(host), "standalone agent opened")
    vim.cmd("stopinsert")

    assert(context.session.current() == nil, "session.current() stays nil for standalone agent")
    assert(next(context.session.by_tab) == nil, "session.by_tab stays empty for standalone agent")
    assert(context.ava_review.statusline() == "", "statusline() stays empty for standalone agent")

    assert(vim.wait(2000, function() return vim.fn.filereadable(context.state.metadata_log) == 1 end), "standalone agent ran")
    local meta_line = vim.fn.readfile(context.state.metadata_log)[1] or ""
    assert(
        meta_line:find(harness.canonical_path(directory_one) .. "|UNSET|UNSET|UNSET|UNSET|--model opus --effort medium", 1, true) ~= nil,
        "standalone strips AVA_REVIEW_* env vars: " .. meta_line
    )
    assert(meta_line:find("--session-id", 1, true) == nil and meta_line:find("--resume", 1, true) == nil, "standalone skips session flags")

    vim.env.AVA_REVIEW_SOCKET, vim.env.AVA_REVIEW_PR, vim.env.AVA_REVIEW_DIR, vim.env.AVA_REVIEW_COMPARISON = nil, nil, nil, nil
    local original_buffer, original_job = host.agent.buf, host.agent.job
    context.agent.toggle_or_insert()
    assert(not context.agent.is_open(host) and context.agent.has_live_agent(host), "second toggle hides without quitting")
    context.agent.toggle_or_insert()
    vim.cmd("stopinsert")
    assert(context.agent.is_open(host) and host.agent.buf == original_buffer and host.agent.job == original_job, "reuses live agent")

    context.standalone.close_tab(tab_one)
    assert(context.standalone.by_tab[tab_one] == nil and not vim.api.nvim_buf_is_valid(original_buffer), "close_tab cleans buffer")
    assert(vim.fn.jobwait({ original_job }, 2000)[1] ~= -1, "close_tab stops job")
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(directory_one, "rf")
end

local function test_per_tab_isolation_and_tabclose_cleanup(context)
    local harness = context.harness
    local directory_one = harness.create_temp_directory()
    local directory_two = harness.create_temp_directory()

    vim.cmd("tabnew")
    local tab_one = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(directory_one))
    context.agent.toggle_or_insert("claude")
    vim.cmd("stopinsert")
    local host_one = context.standalone.by_tab[tab_one]
    assert(host_one ~= nil and context.agent.has_live_agent(host_one), "tab 1 agent started")

    vim.cmd("tabnew")
    local tab_two = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(directory_two))
    context.agent.toggle_or_insert("codex")
    vim.cmd("stopinsert")
    local host_two = context.standalone.by_tab[tab_two]
    assert(host_two ~= nil and host_two ~= host_one and host_two.agent.kind == "codex", "tab 2 has independent codex host")

    assert(vim.wait(2000, function()
        local joined = table.concat(vim.fn.readfile(context.state.metadata_log), "\n")
        return joined:find(harness.canonical_path(directory_one), 1, true) ~= nil
            and joined:find(harness.canonical_path(directory_two), 1, true) ~= nil
    end), "both tabs launched in their own cwd")

    local second_job, second_buffer = host_two.agent.job, host_two.agent.buf
    vim.cmd("tabclose!")
    assert(vim.wait(2000, function() return context.standalone.by_tab[tab_two] == nil end), "TabClosed cleans tab 2 host")
    assert(vim.fn.jobwait({ second_job }, 2000)[1] ~= -1 and not vim.api.nvim_buf_is_valid(second_buffer), "TabClosed stops job and wipes buffer")
    assert(context.agent.has_live_agent(host_one), "tab 1 standalone agent survives tab 2 close")

    context.standalone.close_tab(tab_one)
    vim.api.nvim_set_current_tabpage(tab_one)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(directory_one, "rf")
    vim.fn.delete(directory_two, "rf")
end

local function test_standalone_respawn_after_exit_uses_updated_tcd(context)
    local harness = context.harness
    local directory_one = harness.create_temp_directory()
    local directory_two = harness.create_temp_directory()

    vim.cmd("tabnew")
    local tab_one = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(directory_one))
    context.agent.toggle_or_insert("claude")
    vim.cmd("stopinsert")
    local host_one = context.standalone.by_tab[tab_one]
    vim.fn.jobstop(host_one.agent.job)
    assert(vim.wait(2000, function() return host_one.agent.exited == true end), "tab 1 job marked exited")

    context.agent.toggle_or_insert()
    assert(not context.agent.is_open(host_one), "toggling exited open agent closes its window")
    vim.cmd.tcd(vim.fn.fnameescape(directory_two))
    local metadata_count_before = #vim.fn.readfile(context.state.metadata_log)
    context.agent.toggle_or_insert()
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function() return #vim.fn.readfile(context.state.metadata_log) > metadata_count_before end), "respawn logged")
    local metadata_lines = vim.fn.readfile(context.state.metadata_log)
    local respawn_line = metadata_lines[#metadata_lines] or ""
    assert(respawn_line:find(harness.canonical_path(directory_two), 1, true) ~= nil, "respawn uses updated :tcd: " .. respawn_line)

    context.standalone.close_tab(tab_one)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(directory_one, "rf")
    vim.fn.delete(directory_two, "rf")
end

local function test_standalone_breakout_tab_hide_returns_to_origin_and_tabclose_cleans_hidden_job(context)
    local saved_direction = context.ava_review.config.agent_direction
    context.ava_review.config.agent_direction = "tab"

    vim.cmd("tabnew")
    local origin_tab = vim.api.nvim_get_current_tabpage()
    context.agent.toggle_or_insert()
    vim.cmd("stopinsert")
    local host = context.standalone.by_tab[origin_tab]
    assert(host ~= nil and context.agent.has_live_agent(host), "breakout standalone agent live")
    local agent_tab = vim.api.nvim_win_get_tabpage(host.agent.win)
    assert(agent_tab ~= origin_tab and vim.api.nvim_get_current_tabpage() == agent_tab, "opened in breakout tab")

    context.agent.toggle_or_insert()
    assert(vim.api.nvim_get_current_tabpage() == origin_tab, "toggle from breakout tab returns to origin tab")
    assert(not context.agent.is_open(host) and context.agent.has_live_agent(host), "breakout hide keeps agent live")

    local hidden_job, hidden_buffer = host.agent.job, host.agent.buf
    vim.cmd("tabclose!")
    assert(vim.wait(2000, function() return context.standalone.by_tab[origin_tab] == nil end), "closing origin tab cleans hidden host")
    assert(vim.fn.jobwait({ hidden_job }, 2000)[1] ~= -1, "closing origin tab stops hidden job")
    assert(not vim.api.nvim_buf_is_valid(hidden_buffer), "closing origin tab wipes hidden buffer")

    context.ava_review.config.agent_direction = saved_direction
end

return function(context)
    test_standalone_toggle_launches_clean_env_and_isolates_review_session(context)
    test_per_tab_isolation_and_tabclose_cleanup(context)
    test_standalone_respawn_after_exit_uses_updated_tcd(context)
    test_standalone_breakout_tab_hide_returns_to_origin_and_tabclose_cleans_hidden_job(context)
end
