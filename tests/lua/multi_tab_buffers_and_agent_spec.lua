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
    return tab1, tab2, engine_log, argv_log
end

local function close_review_tabs(...)
    for _, tab_session in ipairs({ ... }) do
        if tab_session and tab_session.tab and vim.api.nvim_tabpage_is_valid(tab_session.tab) then
            vim.api.nvim_set_current_tabpage(tab_session.tab)
            session.close_current()
        end
    end
end

local function insert_local_anchor_and_save(tab_session, win, buf, thread_id, inserted_line)
    threads_view.draw_on_buffer(tab_session, buf, {
        {
            threadId = thread_id,
            origin = "local",
            anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
            displayLine = 2,
            kind = "local",
            state = "open",
            messages = { { id = thread_id .. "-msg", body = "note" } },
        },
    })
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { inserted_line })
    vim.api.nvim_win_call(win, function()
        vim.cmd("silent write")
    end)
end

local function test_unified_extmarks_survive_sibling_switch_and_close()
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

    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    vim.cmd("enew")
    diff_view.reconcile(tab1)
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, diff_ns, 0, -1, {}) > 0, "diff extmarks preserved for Tab 2")
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, thread_ns, 0, -1, {}) > 0, "thread extmarks preserved for Tab 2")

    session.close_current()
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, diff_ns, 0, -1, {}) > 0, "closing Tab 1 keeps diff extmarks")
    assert(#threads_view.threads_at_cursor(tab2, shared_buf, 2) == 1, "Tab 2 keeps thread on line 2 after Tab 1 closes")
    close_review_tabs(tab2)
end

local function test_split_mode_uses_distinct_bases_and_single_buf_write_post()
    local tab1, tab2, engine_log = create_two_tab_review("split")
    local thread_ns = vim.api.nvim_get_namespaces()["jpr-threads"]

    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local shared_buf = vim.api.nvim_get_current_buf()
    local tab1_win = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[tab1_win] ~= nil end), "Tab 1 opened split diff")

    vim.api.nvim_set_current_tabpage(tab2.tab)
    main_window.edit(tab2, main_window.find(tab2), "README.md")
    local tab2_win = main_window.find_existing(tab2)
    assert(vim.wait(2000, function() return tab2.diff.splits[tab2_win] ~= nil end), "Tab 2 opened split diff")
    assert(tab1.diff.splits[tab1_win].base_buf ~= tab2.diff.splits[tab2_win].base_buf, "distinct base buffers per tab")

    local updates_before = #helpers.read_requests(engine_log, "updateLocalAnchors")
    insert_local_anchor_and_save(tab1, tab2_win, shared_buf, "loc-9", "inserted")
    assert(vim.wait(2000, function() return #helpers.read_requests(engine_log, "updateLocalAnchors") >= updates_before + 1 end), "BufWritePost sent updateLocalAnchors")
    vim.wait(150, function() return false end)
    assert(#helpers.read_requests(engine_log, "updateLocalAnchors") == updates_before + 1, "BufWritePost fires once across tabs")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.close_current()
    assert(vim.api.nvim_win_is_valid(tab2.diff.splits[tab2_win].base_win), "Tab 2 split base stays valid")
    assert(#vim.api.nvim_buf_get_extmarks(shared_buf, thread_ns, 0, -1, {}) > 0, "Tab 2 thread marks survive Tab 1 close")

    local updates_after = #helpers.read_requests(engine_log, "updateLocalAnchors")
    insert_local_anchor_and_save(tab2, tab2_win, shared_buf, "loc-10", "inserted-again")
    assert(vim.wait(2000, function() return #helpers.read_requests(engine_log, "updateLocalAnchors") == updates_after + 1 end), "BufWritePost keeps firing after Tab 1 closes")
    close_review_tabs(tab2)
end

local function test_secondary_tab_uses_fresh_agent_session_isolated_from_primary()
    local tab1, tab2, engine_log, argv_log = create_two_tab_review("unified")

    vim.api.nvim_set_current_tabpage(tab2.tab)
    agent.ensure_open(tab2, nil, { focus = false })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab2) and agent.is_open(tab2) end), "Tab 2 launched fresh agent")
    local launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(#launches == 1 and launches[1].params.fresh == true, "cloned Tab 2 requests fresh=true")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    agent.ensure_open(tab1, nil, { focus = false })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab1) and agent.is_open(tab1) end), "Tab 1 launched primary agent")
    launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(#launches == 2 and launches[2].params.fresh == nil, "primary Tab 1 omits fresh flag")
    assert(tab1.agent.buf ~= tab2.agent.buf and tab1.agent.job ~= tab2.agent.job, "distinct agent terminal and job per tab")

    assert(vim.wait(2000, function() return vim.fn.filereadable(argv_log) == 1 and #vim.fn.readfile(argv_log) >= 2 end), "both agents logged argv")
    local arg_lines = vim.fn.readfile(argv_log)
    assert(arg_lines[1]:match("%-%-session%-id%s+(%S+)") ~= arg_lines[2]:match("%-%-session%-id%s+(%S+)"), "distinct UUIDs per tab")

    vim.api.nvim_set_current_tabpage(tab2.tab)
    agent.toggle(tab2)
    assert(not agent.is_open(tab2) and agent.has_live_agent(tab2) and agent.is_open(tab1), "hiding Tab 2 leaves Tab 1 open")

    vim.fn.jobstop(tab2.agent.job)
    assert(vim.wait(2000, function() return tab2.agent.exited == true end), "Tab 2 agent exited")
    agent.ensure_open(tab2, nil, { focus = false, direction = "horizontal", height = 12 })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab2) and agent.is_open(tab2) end), "Tab 2 relaunched horizontal agent")
    assert(helpers.read_requests(engine_log, "prepareAgentLaunch")[3].params.fresh == true, "restart still sends fresh=true")
    assert(vim.api.nvim_win_get_height(tab2.agent.win) == 12, "horizontal agent honors height=12")

    local tab2_job, tab1_job = tab2.agent.job, tab1.agent.job
    session.close_current()
    assert(vim.fn.jobwait({ tab2_job }, 2000)[1] ~= -1 and vim.fn.jobwait({ tab1_job }, 0)[1] == -1, "closing Tab 2 stops only Tab 2 agent")
    close_review_tabs(tab1)
end

test_unified_extmarks_survive_sibling_switch_and_close()
test_split_mode_uses_distinct_bases_and_single_buf_write_post()
test_secondary_tab_uses_fresh_agent_session_isolated_from_primary()

print("multi_tab_buffers_and_agent_spec: ok")
