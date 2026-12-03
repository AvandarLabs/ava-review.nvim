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
local layout = require("jpr.views.layout")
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

local function test_bare_tabnew_from_editor_panel_stream_conversation_and_splits()
    local tab1, _, _, worktree = setup_review("unified")
    local diff_ns = vim.api.nvim_get_namespaces()["jpr-diff"]

    -- 1. Bare :tabnew from editor file copies sidebar width, u filter, file, cursor, and cwd.
    main_window.edit(tab1, main_window.find(tab1), "README.md", 2)
    vim.api.nvim_win_set_width(tab1.panel.win, 56)
    tab1.panel_hide_viewed = true
    panel_view.render(tab1, tab1.view)
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    vim.cmd("tabnew")
    local tab2 = session.current()
    assert(tab2 ~= nil and tab2 ~= tab1 and tab2.core == tab1.core, ":tabnew clones review into a sibling TabSession")
    assert(vim.uv.fs_realpath(vim.fn.getcwd()) == vim.uv.fs_realpath(worktree), "cloned tab enters review worktree cwd")
    assert(panel_view.is_open(tab2), "cloned tab opens diff sidebar")
    assert(vim.api.nvim_win_get_width(tab2.panel.win) == 56, "cloned tab preserves manual sidebar width 56, got " .. tostring(vim.api.nvim_win_get_width(tab2.panel.win)))
    assert(tab2.panel_hide_viewed == true, "cloned tab inherits panel_hide_viewed")
    local tab2_editor = main_window.find_existing(tab2)
    assert(tab2_editor ~= nil and vim.api.nvim_get_current_win() == tab2_editor, "cloned tab focuses editor")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tab2_editor)):sub(-9) == "README.md", "cloned tab shows README.md")
    assert(vim.api.nvim_win_get_cursor(tab2_editor)[1] == 2, "cloned tab restores cursor line 2")
    assert(vim.wait(2000, function()
        return tab2.diff.applied[tab2_editor] ~= nil and #vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(tab2_editor), diff_ns, 0, -1, {}) > 0
    end), "cloned tab applies diff overlay")

    -- Resizing Tab 2 sidebar leaves Tab 1 sidebar width unchanged.
    vim.api.nvim_win_set_width(tab2.panel.win, 32)
    assert(vim.api.nvim_win_get_width(tab1.panel.win) == 56, "Tab 1 sidebar width stays independent")

    -- 2. :tabnew from diff sidebar panel focuses Tab 3's sidebar at the same row.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    local readme_line = find_panel_line(tab1, "README.md")
    assert(readme_line ~= nil, "README.md row present in sidebar")
    vim.api.nvim_set_current_win(tab1.panel.win)
    vim.api.nvim_win_set_cursor(tab1.panel.win, { readme_line, 0 })
    vim.cmd("tabnew")
    local tab3 = session.current()
    assert(tab3 ~= nil and tab3.core == tab1.core, ":tabnew from sidebar clones review")
    assert(vim.api.nvim_get_current_win() == tab3.panel.win, "focus stays in sidebar when cloned from sidebar")
    assert(vim.api.nvim_win_get_cursor(tab3.panel.win)[1] == readme_line, "sidebar cursor line preserved")

    -- 3. :tabnew with multiple editor splits duplicates both splits.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    vim.cmd("vsplit " .. vim.fn.fnameescape(worktree .. "/src/main.lua"))
    vim.cmd("tabnew")
    local tab4 = session.current()
    local tab4_editors = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab4.tab)) do
        if not main_window.is_side(tab4, win) then
            tab4_editors[#tab4_editors + 1] = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)), ":t")
        end
    end
    table.sort(tab4_editors)
    assert(#tab4_editors == 2 and tab4_editors[1] == "README.md" and tab4_editors[2] == "main.lua", "multi-split editor cloned: " .. vim.inspect(tab4_editors))

    -- 4. :tabnew from full diff stream (split mode) duplicates stream with distinct buffer and left window.
    view_mode.set("split")
    vim.api.nvim_set_current_tabpage(tab2.tab)
    stream_view.show(tab2, { focus = true })
    assert(vim.wait(2000, function()
        return stream_view.is_visible(tab2) and tab2.stream.left_win ~= nil and vim.api.nvim_win_is_valid(tab2.stream.left_win)
    end), "Tab 2 opened split diff stream")
    vim.cmd("tabnew")
    local tab5 = session.current()
    assert(vim.wait(2000, function()
        return stream_view.is_visible(tab5)
            and tab5.stream.buffers.main ~= tab2.stream.buffers.main
            and tab5.stream.left_win ~= nil
            and vim.api.nvim_win_is_valid(tab5.stream.left_win)
    end), "cloned tab duplicates split stream with its own buffer and left window")

    -- 5. :tabnew from Conversation duplicates conversation with distinct buffer.
    vim.api.nvim_set_current_tabpage(tab3.tab)
    session.conversation_current()
    assert(vim.wait(2000, function()
        return tab3.conversation ~= nil and tab3.conversation.layout ~= nil
    end), "Tab 3 opened conversation")
    vim.cmd("tabnew")
    local tab6 = session.current()
    assert(vim.wait(2000, function()
        return tab6.conversation ~= nil
            and tab6.conversation.buf ~= tab3.conversation.buf
            and #vim.fn.win_findbuf(tab6.conversation.buf) > 0
    end), "cloned tab duplicates conversation view with its own buffer")

    close_all_review_tabs()
end

local function test_tabnew_agent_duplication_hidden_agent_no_editor_and_breakout()
    local tab1, engine_log, argv_log = setup_review("unified")
    main_window.edit(tab1, main_window.find(tab1), "README.md")

    -- 1. Open vertical agent in Tab 1, resize to 62, focus it, then :tabnew -> fresh agent opened at width 62.
    agent.ensure_open(tab1, nil, { focus = true })
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab1) and agent.is_open(tab1)
    end), "Tab 1 opened agent")
    vim.cmd("stopinsert")
    vim.api.nvim_win_set_width(tab1.agent.win, 62)
    vim.api.nvim_set_current_win(tab1.agent.win)

    vim.cmd("tabnew")
    local tab2 = session.current()
    assert(tab2 ~= nil and tab2.core == tab1.core, ":tabnew from agent terminal clones review")
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab2) and agent.is_open(tab2)
    end), "cloned tab spawns fresh agent when source agent was open")
    vim.cmd("stopinsert")
    assert(tab2.agent.buf ~= tab1.agent.buf and tab2.agent.job ~= tab1.agent.job, "cloned tab runs a new agent session")
    assert(vim.api.nvim_win_get_width(tab2.agent.win) == 62, "cloned agent preserves manual width 62, got " .. tostring(vim.api.nvim_win_get_width(tab2.agent.win)))
    local launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(launches[#launches].params.fresh == true, "cloned tab requested fresh=true")

    -- 2. Hidden background agent in Tab 1 must NOT open an agent window in cloned Tab 3.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    agent.toggle(tab1)
    assert(not agent.is_open(tab1) and agent.has_live_agent(tab1), "Tab 1 agent hidden in background")
    vim.api.nvim_set_current_win(main_window.find_existing(tab1))
    local launches_before_hidden = #helpers.read_requests(engine_log, "prepareAgentLaunch")
    vim.cmd("tabnew")
    local tab3 = session.current()
    vim.wait(200, function()
        return false
    end)
    assert(tab3 ~= nil and not agent.is_open(tab3) and not agent.has_live_agent(tab3), "hidden background agent does not open agent in cloned tab")
    assert(#helpers.read_requests(engine_log, "prepareAgentLaunch") == launches_before_hidden, "no prepareAgentLaunch sent for hidden agent")

    -- 3. Closed editor (sidebar + open agent only) clones cleanly with no stray editor window.
    vim.api.nvim_set_current_tabpage(tab2.tab)
    vim.api.nvim_win_close(main_window.find_existing(tab2), true)
    assert(vim.wait(1000, function()
        return main_window.find_existing(tab2) == nil
    end), "Tab 2 has no editor window")
    vim.api.nvim_set_current_win(tab2.panel.win)
    vim.cmd("tabnew")
    local tab4 = session.current()
    assert(vim.wait(3000, function()
        return panel_view.is_open(tab4) and agent.is_open(tab4)
    end), "no-editor tab cloned with sidebar and fresh agent")
    vim.cmd("stopinsert")
    assert(main_window.find_existing(tab4) == nil, "no stray editor window created when source tab had no editor")

    -- 4. <C-w>T breakout of agent terminal moves agent without cloning a review.
    vim.api.nvim_set_current_tabpage(tab2.tab)
    vim.api.nvim_set_current_win(tab2.agent.win)
    local agent_buf_before = tab2.agent.buf
    vim.cmd("wincmd T")
    local breakout_tab = vim.api.nvim_get_current_tabpage()
    assert(session.by_tab[breakout_tab] == nil, "<C-w>T agent breakout does not clone a review session")
    assert(vim.api.nvim_win_get_buf(vim.api.nvim_get_current_win()) == agent_buf_before, "breakout tab holds original agent buffer")
    vim.api.nvim_set_current_tabpage(tab2.tab)
    agent.toggle(tab2)

    -- 5. :tabnew from transient floating modal (cheatsheet) does not clone modal and focuses editor.
    vim.api.nvim_set_current_tabpage(tab3.tab)
    vim.api.nvim_set_current_win(main_window.find_existing(tab3))
    cheatsheet.open()
    assert(cheatsheet.is_open(), "cheatsheet float opened")
    vim.cmd("tabnew")
    local tab5 = session.current()
    assert(tab5 ~= nil and tab5.core == tab1.core, ":tabnew from transient float still clones review")
    assert(vim.api.nvim_get_current_win() == main_window.find_existing(tab5), "focus falls back to editor from transient float")
    cheatsheet.close()

    close_all_review_tabs()
    assert(vim.fn.filereadable(argv_log) == 1, "agent script ran")
end

local function test_tabnew_with_file_tab_split_and_internal_bypass()
    local tab1, _, _, worktree = setup_review("unified")
    main_window.edit(tab1, main_window.find(tab1), "README.md")

    -- 1. :tabnew <file> wraps the requested file in cloned review chrome.
    vim.cmd("tabnew " .. vim.fn.fnameescape(worktree .. "/src/main.lua"))
    local tab2 = session.current()
    assert(tab2 ~= nil and tab2.core == tab1.core, ":tabnew <file> clones review chrome")
    assert(panel_view.is_open(tab2), ":tabnew <file> opens sidebar")
    local editor_win = main_window.find_existing(tab2)
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(editor_win)):sub(-8) == "main.lua", ":tabnew <file> keeps requested file in editor")

    -- 2. :tab split while focused on sidebar panel clones full review instead of putting panel buf in editor.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    vim.api.nvim_set_current_win(tab1.panel.win)
    vim.cmd("tab split")
    local tab3 = session.current()
    assert(tab3 ~= nil and tab3.core == tab1.core, ":tab split on panel clones review")
    assert(vim.api.nvim_win_get_buf(main_window.find_existing(tab3)) ~= tab1.panel.buf, "editor does not hold raw source panel buffer")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window.find_existing(tab3))):sub(-9) == "README.md", ":tab split on panel duplicates source editor file")

    -- 3. Internal :Jpr open (another PR) does NOT clone PR #7.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    session.start({ worktree = worktree, repo = "octo/other", number = 9 })
    local tab4 = session.current()
    assert(tab4 ~= nil and tab4.number == 9 and tab4.core ~= tab1.core, "internal session.start opens independent review without cloning")

    -- 4. Internal agent_direction = "tab" does NOT clone a second review tab.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    jpr.config.agent_direction = "tab"
    agent.ensure_open(tab1, nil, { focus = true })
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab1) and agent.is_open(tab1)
    end), "tab-direction agent opened")
    vim.cmd("stopinsert")
    local agent_tab = vim.api.nvim_win_get_tabpage(tab1.agent.win)
    assert(agent_tab ~= tab1.tab and session.by_tab[agent_tab] == nil, "agent_direction=tab opens plain agent tab without cloning review")
    jpr.config.agent_direction = "vertical"

    close_all_review_tabs()
    assert(layout ~= nil, "layout loaded")
end

test_bare_tabnew_from_editor_panel_stream_conversation_and_splits()
test_tabnew_agent_duplication_hidden_agent_no_editor_and_breakout()
test_tabnew_with_file_tab_split_and_internal_bypass()

print("multi_tab_clone_spec: ok")
