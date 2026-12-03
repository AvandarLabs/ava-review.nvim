-- Specs for :tabnew / :tab split review layout cloning across panels,
-- fresh agent duplication, tab-local width preservation, <C-w>T breakout,
-- transient floating modal fallback, and internal tabnew suppression.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local agent = require("jpr.agent")
local cheatsheet = require("jpr.views.cheatsheet")
local jpr = require("jpr")
local main_window = require("jpr.views.main_window")
local panel_view = require("jpr.views.panel")
local session = require("jpr.session")
local stream_view = require("jpr.views.stream")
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

local function setup_review(mode)
    vim.o.columns = 200
    vim.o.lines = 50
    view_mode.path = vim.fn.tempname()
    view_mode.set(mode or "unified")
    local engine_log = vim.fn.tempname()
    local argv_log = vim.fn.tempname()
    local agent_script = create_fake_agent_script(argv_log)
    vim.env.FAKE_ENGINE_LOG = engine_log
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "new", "line3" }, worktree .. "/README.md")
    vim.fn.writefile({ "local x = 1", "local y = 2" }, worktree .. "/src/main.lua")

    jpr.setup({
        binary = fake_engine,
        claude_cmd = agent_script,
        panel_width = 40,
        agent_width = 50,
        agent_load_toggleterm = false,
        view = mode or "unified",
    })
    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized")
    return tab1, engine_log, argv_log, worktree
end

local function close_all_review_tabs()
    local tabs = {}
    for tab in pairs(session.by_tab) do
        if vim.api.nvim_tabpage_is_valid(tab) then
            tabs[#tabs + 1] = tab
        end
    end
    for _, tab in ipairs(tabs) do
        if vim.api.nvim_tabpage_is_valid(tab) then
            vim.api.nvim_set_current_tabpage(tab)
            session.close_current()
        end
    end
end

local function find_panel_line(tab_session, target_path)
    for line, path in pairs(tab_session.panel.paths or {}) do
        if path == target_path then
            return line
        end
    end
    return nil
end

local function test_tabnew_clones_editor_width_filter_and_sidebar_focus()
    local tab1, _, _, worktree = setup_review("unified")
    local diff_ns = vim.api.nvim_get_namespaces()["jpr-diff"]

    main_window.edit(tab1, main_window.find(tab1), "README.md", 2)
    vim.api.nvim_win_set_width(tab1.panel.win, 56)
    tab1.panel_hide_viewed = true
    panel_view.render(tab1, tab1.view)
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    vim.cmd("tabnew")
    local tab2 = session.current()
    assert(tab2 ~= nil and tab2 ~= tab1 and tab2.core == tab1.core, ":tabnew clones sibling TabSession")
    assert(vim.uv.fs_realpath(vim.fn.getcwd()) == vim.uv.fs_realpath(worktree), "cloned tab enters worktree cwd")
    assert(panel_view.is_open(tab2) and vim.api.nvim_win_get_width(tab2.panel.win) == 56, "sidebar width 56 preserved")
    assert(tab2.panel_hide_viewed == true, "panel_hide_viewed inherited")
    local tab2_editor = main_window.find_existing(tab2)
    assert(vim.api.nvim_get_current_win() == tab2_editor and vim.api.nvim_win_get_cursor(tab2_editor)[1] == 2, "editor focus and cursor preserved")
    assert(vim.wait(2000, function()
        return tab2.diff.applied[tab2_editor] ~= nil and #vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(tab2_editor), diff_ns, 0, -1, {}) > 0
    end), "cloned tab applies diff overlay")

    vim.api.nvim_win_set_width(tab2.panel.win, 32)
    assert(vim.api.nvim_win_get_width(tab1.panel.win) == 56, "sidebar resize stays tab-specific")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    local readme_line = find_panel_line(tab1, "README.md")
    vim.api.nvim_set_current_win(tab1.panel.win)
    vim.api.nvim_win_set_cursor(tab1.panel.win, { readme_line, 0 })
    vim.cmd("tabnew")
    local tab3 = session.current()
    assert(vim.api.nvim_get_current_win() == tab3.panel.win and vim.api.nvim_win_get_cursor(tab3.panel.win)[1] == readme_line, "sidebar focus and cursor preserved")
    close_all_review_tabs()
end

local function test_tabnew_clones_multi_split_editor_layout()
    local tab1, _, _, worktree = setup_review("unified")
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    vim.cmd("vsplit " .. vim.fn.fnameescape(worktree .. "/src/main.lua"))
    vim.cmd("tabnew")
    local tab2 = session.current()
    local names = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab2.tab)) do
        if not main_window.is_side(tab2, win) then
            names[#names + 1] = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)), ":t")
        end
    end
    table.sort(names)
    assert(#names == 2 and names[1] == "README.md" and names[2] == "main.lua", "multi-split editor cloned")
    close_all_review_tabs()
end

local function test_tabnew_clones_split_stream_and_conversation_buffers()
    local tab1 = setup_review("split")
    assert(vim.wait(2000, function()
        return stream_view.is_visible(tab1) and tab1.stream.left_win ~= nil and vim.api.nvim_win_is_valid(tab1.stream.left_win)
    end), "Tab 1 opened split stream")
    vim.cmd("tabnew")
    local tab2 = session.current()
    assert(vim.wait(2000, function()
        return stream_view.is_visible(tab2)
            and tab2.stream.buffers.main ~= tab1.stream.buffers.main
            and tab2.stream.left_win ~= nil
            and vim.api.nvim_win_is_valid(tab2.stream.left_win)
    end), "cloned tab duplicates split stream with distinct buffer and left window")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.conversation_current()
    assert(vim.wait(2000, function() return tab1.conversation ~= nil and tab1.conversation.layout ~= nil end), "Tab 1 opened conversation")
    vim.cmd("tabnew")
    local tab3 = session.current()
    assert(vim.wait(2000, function()
        return tab3.conversation ~= nil and tab3.conversation.buf ~= tab1.conversation.buf and #vim.fn.win_findbuf(tab3.conversation.buf) > 0
    end), "cloned tab duplicates conversation with distinct buffer")
    close_all_review_tabs()
end

local function test_tabnew_duplicates_open_agent_fresh_and_skips_hidden_agent()
    local tab1, engine_log, argv_log = setup_review("unified")
    main_window.edit(tab1, main_window.find(tab1), "README.md")

    agent.ensure_open(tab1, nil, { focus = true })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab1) and agent.is_open(tab1) end), "Tab 1 opened agent")
    vim.cmd("stopinsert")
    vim.api.nvim_win_set_width(tab1.agent.win, 62)
    vim.api.nvim_set_current_win(tab1.agent.win)

    vim.cmd("tabnew")
    local tab2 = session.current()
    assert(vim.wait(3000, function() return agent.has_live_agent(tab2) and agent.is_open(tab2) end), "cloned tab opens fresh agent")
    vim.cmd("stopinsert")
    assert(tab2.agent.buf ~= tab1.agent.buf and tab2.agent.job ~= tab1.agent.job, "cloned tab runs a new agent session")
    assert(vim.api.nvim_win_get_width(tab2.agent.win) == 62, "cloned agent preserves manual width 62")
    local launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(launches[#launches].params.fresh == true, "cloned tab requested fresh=true")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    agent.toggle(tab1)
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    local launches_before = #helpers.read_requests(engine_log, "prepareAgentLaunch")
    vim.cmd("tabnew")
    local tab3 = session.current()
    vim.wait(200, function() return false end)
    assert(not agent.is_open(tab3) and not agent.has_live_agent(tab3), "hidden background agent does not open in clone")
    assert(#helpers.read_requests(engine_log, "prepareAgentLaunch") == launches_before, "no launch RPC for hidden agent")
    assert(vim.fn.filereadable(argv_log) == 1, "agent process ran")
    close_all_review_tabs()
end

local function test_tabnew_handles_no_editor_breakout_and_transient_float()
    local tab1 = setup_review("unified")
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    agent.ensure_open(tab1, nil, { focus = false })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab1) and agent.is_open(tab1) end), "Tab 1 opened agent")

    vim.api.nvim_win_close(main_window.find_existing(tab1), true)
    assert(vim.wait(1000, function() return main_window.find_existing(tab1) == nil end), "Tab 1 editor closed")
    vim.api.nvim_set_current_win(tab1.panel.win)
    vim.cmd("tabnew")
    local tab2 = session.current()
    assert(vim.wait(3000, function() return panel_view.is_open(tab2) and agent.is_open(tab2) end), "no-editor tab cloned")
    vim.cmd("stopinsert")
    assert(main_window.find_existing(tab2) == nil, "no stray editor window created when source had no editor")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(tab1.agent.win)
    local agent_buf_before = tab1.agent.buf
    vim.cmd("wincmd T")
    local breakout_tab = vim.api.nvim_get_current_tabpage()
    assert(session.by_tab[breakout_tab] == nil and vim.api.nvim_get_current_buf() == agent_buf_before, "<C-w>T does not clone review")
    vim.api.nvim_set_current_tabpage(tab1.tab)
    agent.toggle(tab1)

    vim.api.nvim_set_current_tabpage(tab1.tab)
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    cheatsheet.open()
    vim.cmd("tabnew")
    local tab3 = session.current()
    assert(tab3 ~= nil and vim.api.nvim_get_current_win() == main_window.find_existing(tab3), "transient float falls back to editor")
    cheatsheet.close()
    close_all_review_tabs()
end

local function test_tabnew_file_from_panel_tab_split_and_internal_bypass()
    local tab1, _, _, worktree = setup_review("unified")
    main_window.edit(tab1, main_window.find(tab1), "README.md")

    -- :tabnew <file> run while focused in the sidebar focuses the opened file.
    vim.api.nvim_set_current_win(tab1.panel.win)
    vim.cmd("tabnew " .. vim.fn.fnameescape(worktree .. "/src/main.lua"))
    local tab2 = session.current()
    local tab2_editor = main_window.find_existing(tab2)
    assert(tab2 ~= nil and tab2.core == tab1.core and panel_view.is_open(tab2), ":tabnew <file> clones review chrome")
    assert(vim.api.nvim_get_current_win() == tab2_editor, ":tabnew <file> from panel focuses opened file")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tab2_editor)):sub(-8) == "main.lua", ":tabnew <file> keeps requested file")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(tab1.panel.win)
    vim.cmd("tab split")
    local tab3 = session.current()
    assert(vim.api.nvim_win_get_buf(main_window.find_existing(tab3)) ~= tab1.panel.buf, ":tab split does not open raw panel buffer")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window.find_existing(tab3))):sub(-9) == "README.md", ":tab split duplicates source file")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.start({ worktree = worktree, repo = "octo/other", number = 9 })
    assert(session.current().number == 9 and session.current().core ~= tab1.core, "internal session.start bypasses cloning")

    vim.api.nvim_set_current_tabpage(tab1.tab)
    jpr.config.agent_direction = "tab"
    agent.ensure_open(tab1, nil, { focus = true })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab1) and agent.is_open(tab1) end), "tab-direction agent opened")
    vim.cmd("stopinsert")
    local agent_tab = vim.api.nvim_win_get_tabpage(tab1.agent.win)
    assert(agent_tab ~= tab1.tab and session.by_tab[agent_tab] == nil, "agent_direction=tab bypasses cloning")
    jpr.config.agent_direction = "vertical"
    close_all_review_tabs()
end

test_tabnew_clones_editor_width_filter_and_sidebar_focus()
test_tabnew_clones_multi_split_editor_layout()
test_tabnew_clones_split_stream_and_conversation_buffers()
test_tabnew_duplicates_open_agent_fresh_and_skips_hidden_agent()
test_tabnew_handles_no_editor_breakout_and_transient_float()
test_tabnew_file_from_panel_tab_split_and_internal_bypass()

print("multi_tab_clone_spec: ok")
