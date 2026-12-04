-- Specs for diff sidebar open-target shortcuts (<C-t> new tab, <C-v> vsplit,
-- <C-x> hsplit), last_editor_win tracking, split-diff adjacency with
-- splitright/splitbelow=false, closed-editor fallback, unsafe path rejection,
-- gv in multi-split editors (including split-diff base windows), and custom keys.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local agent = require("jpr.agent")
local jpr = require("jpr")
local main_window = require("jpr.views.main_window")
local notify = require("jpr.notify")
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

local function create_rich_view(base_view)
    local rich = vim.deepcopy(base_view)
    rich.files = {
        { path = "src/main.lua", additions = 2, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "src/extra.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "README.md", additions = 2, deletions = 1, viewed = "UNVIEWED", threads = 1 },
    }
    rich.tree = {
        { depth = 0, name = "src", dir = "src" },
        { depth = 1, name = "main.lua", file = 0 },
        { depth = 1, name = "extra.lua", file = 1 },
        { depth = 0, name = "README.md", file = 2 },
    }
    return rich
end

local function setup_multi_file_review(opts)
    local options = opts or {}
    vim.o.columns, vim.o.lines = 200, 50
    view_mode.path = vim.fn.tempname()
    view_mode.set(options.mode or "unified")
    local engine_log, set_viewed_file = vim.fn.tempname(), vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = engine_log
    vim.env.FAKE_ENGINE_SET_VIEWED_FILE = set_viewed_file
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    vim.fn.writefile({ "local a = 1", "local b = 2" }, worktree .. "/src/main.lua")
    vim.fn.writefile({ "local c = 3" }, worktree .. "/src/extra.lua")

    local setup_opts = {
        binary = fake_engine,
        claude_cmd = create_fake_agent_script(vim.fn.tempname()),
        panel_width = 40,
        agent_width = 50,
        agent_load_toggleterm = false,
        view = options.mode or "unified",
        keys = options.keys,
    }
    jpr.setup(setup_opts)
    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized")
    session.show_panel_only(tab1, create_rich_view(tab1.view))
    return tab1, engine_log, worktree, set_viewed_file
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
    jpr.setup({})
    vim.env.FAKE_ENGINE_SET_VIEWED_FILE = nil
end

local function find_row_line(tab_session, predicate)
    for _, line in ipairs(tab_session.panel.selectable_lines or {}) do
        local row = tab_session.panel.rows[line]
        if row and predicate(row, line) then
            return line
        end
    end
    return nil
end

local function focus_panel_row(tab_session, line)
    vim.api.nvim_set_current_tabpage(tab_session.tab)
    vim.api.nvim_set_current_win(tab_session.panel.win)
    vim.api.nvim_win_set_cursor(tab_session.panel.win, { line, 0 })
end

local function list_editor_windows(tab_session)
    local wins = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab_session.tab)) do
        if not main_window.is_side(tab_session, win) then
            wins[#wins + 1] = win
        end
    end
    return wins
end

local function test_ctrl_t_opens_file_with_cloned_width_filter_and_fresh_agent()
    local tab1, engine_log = setup_multi_file_review({ mode = "unified" })
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    tab1.panel_hide_viewed = true
    panel_view.render(tab1, tab1.view)
    agent.ensure_open(tab1, nil, { focus = false })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab1) and agent.is_open(tab1) end), "Tab 1 opened agent")
    vim.api.nvim_win_set_width(tab1.panel.win, 54)

    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/main.lua" end))
    helpers.press_key("<C-t>")

    local tab2 = session.current()
    local tab2_editor = main_window.find_existing(tab2)
    assert(tab2 ~= tab1 and tab2.core == tab1.core, "<C-t> opens sibling review tab")
    assert(vim.api.nvim_get_current_win() == tab2_editor, "<C-t> focuses new editor")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tab2_editor)):sub(-8) == "main.lua", "<C-t> opens src/main.lua")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window.find_existing(tab1))):sub(-9) == "README.md", "Tab 1 unchanged")
    assert(tab2.panel_hide_viewed == true, "<C-t> inherits panel_hide_viewed")
    assert(vim.wait(3000, function() return agent.has_live_agent(tab2) and agent.is_open(tab2) end), "<C-t> opens fresh agent")
    assert(tab2.agent.buf ~= tab1.agent.buf and helpers.read_requests(engine_log, "prepareAgentLaunch")[2].params.fresh == true, "fresh agent launched")
    assert(vim.api.nvim_win_get_width(tab2.panel.win) == 54, "<C-t> preserves sidebar width 54")
    close_all_review_tabs()
end

local function test_ctrl_t_opens_summary_and_conversation_in_new_tab()
    local tab1 = setup_multi_file_review({ mode = "unified" })
    focus_panel_row(tab1, tab1.panel.summary_line)
    helpers.press_key("<C-t>")
    local tab_summary = session.current()
    assert(tab_summary.core == tab1.core and vim.api.nvim_get_current_buf() == tab_summary.conversation.buf, "<C-t> opens summary in new tab")

    focus_panel_row(tab1, tab1.panel.conversation_line)
    helpers.press_key("<C-t>")
    local tab_conv = session.current()
    assert(tab_conv.core == tab1.core and vim.api.nvim_get_current_buf() == tab_conv.conversation.buf, "<C-t> opens conversation in new tab")
    close_all_review_tabs()
end

local function test_vsplit_and_hsplit_preserve_split_diff_adjacency_and_stream()
    local tab1 = setup_multi_file_review({ mode = "split" })
    vim.o.splitright, vim.o.splitbelow = false, false

    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local readme_win = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[readme_win] ~= nil end), "README.md split diff opened")
    local readme_base_win = tab1.diff.splits[readme_win].base_win

    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/main.lua" end))
    helpers.press_key("<C-v>")
    local main_win = vim.api.nvim_get_current_win()
    assert(vim.wait(2000, function() return tab1.diff.splits[main_win] ~= nil end), "main.lua split diff opened")
    local c1 = vim.api.nvim_win_get_position(readme_base_win)[2]
    local c2 = vim.api.nvim_win_get_position(readme_win)[2]
    local c3 = vim.api.nvim_win_get_position(tab1.diff.splits[main_win].base_win)[2]
    local c4 = vim.api.nvim_win_get_position(main_win)[2]
    assert(c1 < c2 and c2 < c3 and c3 < c4, "split-diff pairs stay adjacent when splitright=false")

    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/extra.lua" end))
    helpers.press_key("<C-x>")
    local extra_win = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_win_get_position(extra_win)[1] > vim.api.nvim_win_get_position(main_win)[1], "<C-x> opens below anchor")
    close_all_review_tabs()

    local tab_stream = setup_multi_file_review({ mode = "split" })
    assert(vim.wait(2000, function() return stream_view.is_visible(tab_stream) and vim.api.nvim_win_is_valid(tab_stream.stream.left_win) end), "split stream visible")
    focus_panel_row(tab_stream, tab_stream.panel.conversation_line)
    helpers.press_key("<C-v>")
    assert(vim.api.nvim_get_current_buf() == tab_stream.conversation.buf and vim.api.nvim_win_is_valid(tab_stream.stream.left_win), "conversation vsplit preserves split stream")
    close_all_review_tabs()
end

local function test_closed_editor_fallback_dir_noops_and_unsafe_path_rejection()
    local tab1 = setup_multi_file_review({ mode = "unified" })
    vim.api.nvim_win_close(main_window.find_existing(tab1), true)
    local readme_line = find_row_line(tab1, function(row) return row.kind == "file" and row.path == "README.md" end)
    focus_panel_row(tab1, readme_line)
    helpers.press_key("<C-v>")
    assert(#list_editor_windows(tab1) == 1, "<C-v> opens main editor when editor is closed")

    local dir_line = find_row_line(tab1, function(row) return row.kind == "dir" and row.path == "src" end)
    local tabs_before, editors_before = #vim.api.nvim_list_tabpages(), #list_editor_windows(tab1)
    for _, key in ipairs({ "<C-t>", "<C-v>", "<C-x>" }) do
        focus_panel_row(tab1, dir_line)
        helpers.press_key(key)
        assert(#vim.api.nvim_list_tabpages() == tabs_before and #list_editor_windows(tab1) == editors_before, key .. " on dir is a no-op")
    end

    tab1.panel.paths[readme_line] = "../outside.txt"
    tab1.panel.rows[readme_line].path = "../outside.txt"
    local errors = {}
    notify.set_listener(function(kind, msg)
        if kind == "error" then
            errors[#errors + 1] = msg
        end
    end)
    for _, key in ipairs({ "<C-t>", "<C-v>", "<C-x>" }) do
        focus_panel_row(tab1, readme_line)
        helpers.press_key(key)
    end
    notify.set_listener(nil)
    notify.clear()
    assert(#errors == 3 and #vim.api.nvim_list_tabpages() == tabs_before and #list_editor_windows(tab1) == editors_before, "unsafe path rejected without creating windows/tabs")
    close_all_review_tabs()
end

local function test_last_editor_tracking_gv_from_split_and_base_win_and_custom_keys()
    local tab1, _, _, set_viewed_file = setup_multi_file_review({ mode = "split" })
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local first_editor = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[first_editor] ~= nil end), "README.md split diff ready")
    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/main.lua" end))
    helpers.press_key("<C-v>")
    local second_editor = vim.api.nvim_get_current_win()

    vim.api.nvim_set_current_win(second_editor)
    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/extra.lua" end))
    helpers.press_key("<CR>")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(first_editor)):sub(-9) == "README.md", "first editor kept README.md")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(second_editor)):sub(-9) == "extra.lua", "<CR> replaced last_editor_win")

    -- gv pressed from first_editor's split-diff base window advances first_editor, not second_editor.
    vim.api.nvim_set_current_win(tab1.diff.splits[first_editor].base_win)
    local viewed_payload = vim.deepcopy(tab1.view)
    viewed_payload.files[3].viewed, viewed_payload.viewedCount = "VIEWED", 1
    vim.fn.writefile({ vim.json.encode(viewed_payload) }, set_viewed_file)
    session.toggle_viewed_current()
    assert(vim.wait(2000, function()
        return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(first_editor)):sub(-8) == "main.lua"
    end), "gv from base_win advanced paired first_editor")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(second_editor)):sub(-9) == "extra.lua", "gv left second_editor untouched")
    vim.fn.delete(set_viewed_file)
    close_all_review_tabs()

    local custom_tab = setup_multi_file_review({ mode = "unified", keys = { panel_open_tab = "T", panel_open_split = false } })
    assert(helpers.has_buffer_map(custom_tab.panel.buf, "n", "T") and not helpers.has_buffer_map(custom_tab.panel.buf, "n", "<C-t>"), "custom panel_open_tab bound")
    assert(not helpers.has_buffer_map(custom_tab.panel.buf, "n", "<C-x>"), "disabled panel_open_split unbound")
    close_all_review_tabs()
end

test_ctrl_t_opens_file_with_cloned_width_filter_and_fresh_agent()
test_ctrl_t_opens_summary_and_conversation_in_new_tab()
test_vsplit_and_hsplit_preserve_split_diff_adjacency_and_stream()
test_closed_editor_fallback_dir_noops_and_unsafe_path_rejection()
test_last_editor_tracking_gv_from_split_and_base_win_and_custom_keys()

print("panel_open_targets_spec: ok")
