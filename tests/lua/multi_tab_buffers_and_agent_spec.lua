-- Multi-tab shared buffer extmark retention, single BufWritePost per core,
-- and per-tab fresh coding-agent session isolation specs.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local agent = require("jpr.agent")
local diff_view = require("jpr.views.diff")
local jpr = require("jpr")
local main_window = require("jpr.views.main_window")
local panel_view = require("jpr.views.panel")
local session = require("jpr.session")
local threads_view = require("jpr.views.threads")
local view_mode = require("jpr.view_mode")

local fake_engine = root .. "/tests/lua/fixtures/fake_engine.sh"

local function create_fake_agent_script(argv_log)
    local script_path = vim.fn.tempname() .. ".sh"
    vim.fn.writefile({
        "#!/bin/sh",
        'printf "%s\\n" "$*" >> "' .. argv_log .. '"',
        "printf '\\033[?2004h'",
        "cat",
    }, script_path)
    vim.uv.fs_chmod(script_path, tonumber("755", 8))
    return script_path
end

local function create_two_tab_review(mode)
    vim.o.columns = 180
    vim.o.lines = 50
    view_mode.path = vim.fn.tempname()
    view_mode.set(mode or "unified")
    local engine_log = vim.fn.tempname()
    local argv_log = vim.fn.tempname()
    local agent_script = create_fake_agent_script(argv_log)
    vim.env.FAKE_ENGINE_LOG = engine_log
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    vim.fn.writefile({ "local x = 1" }, worktree .. "/src/main.lua")

    jpr.setup({
        binary = fake_engine,
        claude_cmd = agent_script,
        agent_load_toggleterm = false,
        view = mode or "unified",
    })

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized")

    require("jpr.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local tab2_handle = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(worktree))
    local tab2 = session.attach_tab_session(tab1.core, tab2_handle, { is_cloned = true, stream_opened = true })
    panel_view.open(tab2)
    return tab1, tab2, engine_log, argv_log, worktree
end

local function close_review_tabs(...)
    for _, tab_session in ipairs({ ... }) do
        if tab_session and tab_session.tab and vim.api.nvim_tabpage_is_valid(tab_session.tab) then
            vim.api.nvim_set_current_tabpage(tab_session.tab)
            session.close_current()
        end
    end
end

local function test_shared_buffer_extmarks_survive_sibling_switch_and_close_unified()
    local tab1, tab2 = create_two_tab_review("unified")
    local diff_ns = vim.api.nvim_get_namespaces()["jpr-diff"]
    local thread_ns = vim.api.nvim_get_namespaces()["jpr-threads"]

    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local shared_buf = vim.api.nvim_get_current_buf()
    assert(vim.wait(2000, function()
        return #vim.api.nvim_buf_get_extmarks(shared_buf, diff_ns, 0, -1, {}) > 0
            and #vim.api.nvim_buf_get_extmarks(shared_buf, thread_ns, 0, -1, {}) > 0
    end), "Tab 1 drew diff and thread extmarks on README.md")

    vim.api.nvim_set_current_tabpage(tab2.tab)
    main_window.edit(tab2, main_window.find(tab2), "README.md")
    local tab2_win = main_window.find_existing(tab2)
    assert(vim.wait(2000, function()
        return tab2.diff.applied[tab2_win] ~= nil
    end), "Tab 2 applied diff on shared README.md buffer")

    -- Switch Tab 1 away from README.md and close Tab 1.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    vim.cmd("enew")
    diff_view.reconcile(tab1)
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, diff_ns, 0, -1, {}) > 0, "switching Tab 1 away preserves diff extmarks for Tab 2")
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, thread_ns, 0, -1, {}) > 0, "switching Tab 1 away preserves thread extmarks for Tab 2")

    session.close_current()
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, diff_ns, 0, -1, {}) > 0, "closing Tab 1 preserves diff extmarks for Tab 2")
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, thread_ns, 0, -1, {}) > 0, "closing Tab 1 preserves thread extmarks for Tab 2")
    assert(#threads_view.threads_at_cursor(tab2, shared_buf, 2) == 1, "Tab 2 still resolves thread on line 2 after Tab 1 closes")

    close_review_tabs(tab2)
end

local function test_shared_buffer_split_mode_and_single_buf_write_post()
    local tab1, tab2, engine_log = create_two_tab_review("split")
    local thread_ns = vim.api.nvim_get_namespaces()["jpr-threads"]

    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local shared_buf = vim.api.nvim_get_current_buf()
    local tab1_win = main_window.find_existing(tab1)
    assert(vim.wait(2000, function()
        return tab1.diff.splits[tab1_win] ~= nil
    end), "Tab 1 opened split diff base window")

    vim.api.nvim_set_current_tabpage(tab2.tab)
    main_window.edit(tab2, main_window.find(tab2), "README.md")
    local tab2_win = main_window.find_existing(tab2)
    assert(vim.wait(2000, function()
        return tab2.diff.splits[tab2_win] ~= nil
    end), "Tab 2 opened independent split diff base window")
    assert(tab1.diff.splits[tab1_win].base_buf ~= tab2.diff.splits[tab2_win].base_buf, "each tab owns its own base buffer in split mode")

    -- Inject a local anchor on line 2, shift it by inserting a line above, and save once.
    threads_view.draw_on_buffer(tab1, shared_buf, {
        {
            threadId = "loc-9",
            origin = "local",
            anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
            displayLine = 2,
            kind = "local",
            state = "open",
            messages = { { id = "loc-m-9", body = "note" } },
        },
    })
    vim.api.nvim_buf_set_lines(shared_buf, 0, 0, false, { "inserted" })
    local updates_before = #helpers.read_requests(engine_log, "updateLocalAnchors")
    vim.api.nvim_win_call(tab2_win, function()
        vim.cmd("silent write")
    end)
    assert(vim.wait(2000, function()
        return #helpers.read_requests(engine_log, "updateLocalAnchors") >= updates_before + 1
    end), "BufWritePost sent updateLocalAnchors")
    vim.wait(150, function()
        return false
    end)
    assert(
        #helpers.read_requests(engine_log, "updateLocalAnchors") == updates_before + 1,
        "BufWritePost fires exactly once across sibling tabs, got " .. tostring(#helpers.read_requests(engine_log, "updateLocalAnchors") - updates_before)
    )

    -- Close Tab 1: Tab 2's split diff and RIGHT-side thread marks stay intact, and BufWritePost still fires.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.close_current()
    assert(vim.api.nvim_win_is_valid(tab2.diff.splits[tab2_win].base_win), "Tab 2 split base window stays valid after Tab 1 closes")
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, thread_ns, 0, -1, {}) > 0, "Tab 2 RIGHT-side thread marks survive Tab 1 close")

    threads_view.draw_on_buffer(tab2, shared_buf, {
        {
            threadId = "loc-10",
            origin = "local",
            anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
            displayLine = 2,
            kind = "local",
            state = "open",
            messages = { { id = "loc-m-10", body = "after close" } },
        },
    })
    vim.api.nvim_buf_set_lines(shared_buf, 0, 0, false, { "inserted-again" })
    local updates_after_close = #helpers.read_requests(engine_log, "updateLocalAnchors")
    vim.api.nvim_win_call(tab2_win, function()
        vim.cmd("silent write")
    end)
    assert(vim.wait(2000, function()
        return #helpers.read_requests(engine_log, "updateLocalAnchors") == updates_after_close + 1
    end), "BufWritePost still fires on core after Tab 1 closes")

    close_review_tabs(tab2)
end

local function test_per_tab_fresh_agent_isolation_and_custom_size()
    local tab1, tab2, engine_log, argv_log = create_two_tab_review("unified")

    -- Cloned Tab 2 opens agent BEFORE primary Tab 1 ever opens one.
    vim.api.nvim_set_current_tabpage(tab2.tab)
    agent.ensure_open(tab2, nil, { focus = false })
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab2) and agent.is_open(tab2)
    end), "Tab 2 launched fresh agent")
    local launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(#launches == 1 and launches[1].params.fresh == true, "cloned Tab 2 requests fresh=true: " .. vim.inspect(launches))

    -- Primary Tab 1 now opens its agent -> non-fresh primary session with distinct UUID.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    agent.ensure_open(tab1, nil, { focus = false })
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab1) and agent.is_open(tab1)
    end), "Tab 1 launched primary agent")
    launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(#launches == 2 and launches[2].params.fresh == nil, "primary Tab 1 omits fresh flag: " .. vim.inspect(launches[2]))
    assert(tab1.agent.buf ~= tab2.agent.buf and tab1.agent.job ~= tab2.agent.job, "each tab owns a distinct agent terminal and job")

    assert(vim.wait(2000, function()
        return vim.fn.filereadable(argv_log) == 1 and #vim.fn.readfile(argv_log) >= 2
    end), "both fake agent processes logged their argv")
    local arg_lines = vim.fn.readfile(argv_log)
    local tab2_id = arg_lines[1]:match("%-%-session%-id%s+(%S+)")
    local tab1_id = arg_lines[2]:match("%-%-session%-id%s+(%S+)")
    assert(tab2_id ~= nil and tab1_id ~= nil and tab2_id ~= tab1_id, "Tab 1 and Tab 2 received distinct session IDs: " .. vim.inspect(arg_lines))

    -- Hiding Tab 2's agent leaves Tab 1's agent open.
    vim.api.nvim_set_current_tabpage(tab2.tab)
    agent.toggle(tab2)
    assert(not agent.is_open(tab2) and agent.has_live_agent(tab2), "Tab 2 agent hidden while job stays alive")
    assert(agent.is_open(tab1), "Tab 1 agent stays open when Tab 2 hides its agent")

    -- Exiting Tab 2's agent and restarting via ensure_open sends fresh=true again with custom horizontal size.
    vim.fn.jobstop(tab2.agent.job)
    assert(vim.wait(2000, function()
        return tab2.agent.exited == true
    end), "Tab 2 agent exited")
    agent.ensure_open(tab2, nil, { focus = false, direction = "horizontal", height = 12 })
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab2) and agent.is_open(tab2)
    end), "Tab 2 relaunched fresh horizontal agent")
    launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(#launches == 3 and launches[3].params.fresh == true, "restarting secondary tab agent sends fresh=true")
    assert(vim.api.nvim_win_get_height(tab2.agent.win) == 12, "horizontal agent honors height=12, got " .. tostring(vim.api.nvim_win_get_height(tab2.agent.win)))

    -- Closing Tab 2 stops only Tab 2's agent job; Tab 1's agent stays alive.
    local tab2_job = tab2.agent.job
    local tab1_job = tab1.agent.job
    vim.api.nvim_set_current_tabpage(tab2.tab)
    session.close_current()
    assert(vim.fn.jobwait({ tab2_job }, 2000)[1] ~= -1, "closing Tab 2 stopped Tab 2 agent job")
    assert(vim.fn.jobwait({ tab1_job }, 0)[1] == -1, "Tab 1 agent job remains alive after Tab 2 closes")

    close_review_tabs(tab1)
end

test_shared_buffer_extmarks_survive_sibling_switch_and_close_unified()
test_shared_buffer_split_mode_and_single_buf_write_post()
test_per_tab_fresh_agent_isolation_and_custom_size()

print("multi_tab_buffers_and_agent_spec: ok")
