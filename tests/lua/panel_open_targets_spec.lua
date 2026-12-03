-- Specs for diff sidebar open-target shortcuts (<C-t> new tab, <C-v> vsplit,
-- <C-x> hsplit), last_editor_win tracking, split-diff adjacency with
-- splitright/splitbelow=false, closed-editor fallback, unsafe path rejection,
-- gv in multi-split editors, and custom/disabled config.keys overrides.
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

local function setup_multi_file_review(opts)
    local options = opts or {}
    vim.o.columns = 200
    vim.o.lines = 50
    view_mode.path = vim.fn.tempname()
    view_mode.set(options.mode or "unified")
    local engine_log = vim.fn.tempname()
    local set_viewed_file = vim.fn.tempname()
    local argv_log = vim.fn.tempname()
    local agent_script = create_fake_agent_script(argv_log)
    vim.env.FAKE_ENGINE_LOG = engine_log
    vim.env.FAKE_ENGINE_SET_VIEWED_FILE = set_viewed_file
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree .. "/src", "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    vim.fn.writefile({ "local a = 1", "local b = 2" }, worktree .. "/src/main.lua")
    vim.fn.writefile({ "local c = 3" }, worktree .. "/src/extra.lua")

    local setup_opts = {
        binary = fake_engine,
        claude_cmd = agent_script,
        panel_width = 40,
        agent_width = 50,
        agent_load_toggleterm = false,
        view = options.mode or "unified",
    }
    if options.keys then
        setup_opts.keys = options.keys
    end
    jpr.setup(setup_opts)

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized")

    local rich_view = vim.deepcopy(tab1.view)
    rich_view.files = {
        { path = "src/main.lua", additions = 2, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "src/extra.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "README.md", additions = 2, deletions = 1, viewed = "UNVIEWED", threads = 1 },
    }
    rich_view.tree = {
        { depth = 0, name = "src", dir = "src" },
        { depth = 1, name = "main.lua", file = 0 },
        { depth = 1, name = "extra.lua", file = 1 },
        { depth = 0, name = "README.md", file = 2 },
    }
    session.show_panel_only(tab1, rich_view)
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

local function test_ctrl_t_opens_file_summary_and_conversation_in_new_tab_with_fresh_agent()
    local tab1, engine_log = setup_multi_file_review({ mode = "unified" })
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    tab1.panel_hide_viewed = true
    panel_view.render(tab1, tab1.view)
    -- Open agent in Tab 1, then manually resize sidebar to 54 so <C-t> mirrors both.
    agent.ensure_open(tab1, nil, { focus = false })
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab1) and agent.is_open(tab1)
    end), "Tab 1 opened agent")
    vim.api.nvim_win_set_width(tab1.panel.win, 54)
    assert(vim.api.nvim_win_get_width(tab1.panel.win) == 54, "Tab 1 sidebar resized to 54")

    local main_lua_line = find_row_line(tab1, function(row)
        return row.kind == "file" and row.path == "src/main.lua"
    end)
    assert(main_lua_line ~= nil, "src/main.lua row found")
    focus_panel_row(tab1, main_lua_line)
    helpers.press_key("<C-t>")

    local tab2 = session.current()
    assert(tab2 ~= nil and tab2 ~= tab1 and tab2.core == tab1.core, "<C-t> opens a sibling review tab")
    local tab2_editor = main_window.find_existing(tab2)
    assert(vim.api.nvim_get_current_win() == tab2_editor, "<C-t> focuses newly opened file in new tab")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tab2_editor)):sub(-8) == "main.lua", "<C-t> opens src/main.lua")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window.find_existing(tab1))):sub(-9) == "README.md", "Tab 1 stays on README.md")
    assert(tab2.panel_hide_viewed == true, "<C-t> inherits panel_hide_viewed")
    assert(vim.wait(3000, function()
        return agent.has_live_agent(tab2) and agent.is_open(tab2)
    end), "<C-t> opens a fresh agent panel when source tab had agent open")
    assert(tab2.agent.buf ~= tab1.agent.buf, "<C-t> spawns distinct agent session")
    local launches = helpers.read_requests(engine_log, "prepareAgentLaunch")
    assert(launches[#launches].params.fresh == true, "<C-t> agent launch requested fresh=true")
    assert(vim.api.nvim_win_get_width(tab2.panel.win) == 54, "<C-t> preserves sidebar width 54, got " .. tostring(vim.api.nvim_win_get_width(tab2.panel.win)))

    -- Close agent in Tab 1, then test <C-t> on Diff summary and Conversation rows.
    vim.api.nvim_set_current_tabpage(tab1.tab)
    agent.close(tab1)
    focus_panel_row(tab1, tab1.panel.summary_line)
    helpers.press_key("<C-t>")
    local tab3 = session.current()
    assert(tab3 ~= nil and tab3.core == tab1.core and tab3.conversation ~= nil, "<C-t> on Diff summary opens conversation in new tab")
    assert(vim.api.nvim_win_get_buf(vim.api.nvim_get_current_win()) == tab3.conversation.buf, "<C-t> focuses summary buffer")

    focus_panel_row(tab1, tab1.panel.conversation_line)
    helpers.press_key("<C-t>")
    local tab4 = session.current()
    assert(tab4 ~= nil and tab4.core == tab1.core and tab4.conversation ~= nil, "<C-t> on Conversation opens conversation in new tab")

    close_all_review_tabs()
end

local function test_vsplit_hsplit_split_diff_adjacency_and_stream_coexistence()
    local tab1 = setup_multi_file_review({ mode = "split" })
    vim.o.splitright = false
    vim.o.splitbelow = false

    -- Open README.md in split diff mode ([Base README | README.md]).
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local readme_win = main_window.find_existing(tab1)
    assert(vim.wait(2000, function()
        return tab1.diff.splits[readme_win] ~= nil
    end), "README.md opened split diff")
    local readme_base_win = tab1.diff.splits[readme_win].base_win

    -- <C-v> on src/main.lua must open to the RIGHT of README.md (not wedged between Base README and README.md).
    local main_lua_line = find_row_line(tab1, function(row)
        return row.kind == "file" and row.path == "src/main.lua"
    end)
    focus_panel_row(tab1, main_lua_line)
    helpers.press_key("<C-v>")
    local main_win = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_win)):sub(-8) == "main.lua", "<C-v> opens src/main.lua")
    assert(vim.wait(2000, function()
        return tab1.diff.splits[main_win] ~= nil
    end), "src/main.lua gets its own split diff base window")
    local readme_base_col = vim.api.nvim_win_get_position(readme_base_win)[2]
    local readme_col = vim.api.nvim_win_get_position(readme_win)[2]
    local main_base_col = vim.api.nvim_win_get_position(tab1.diff.splits[main_win].base_win)[2]
    local main_col = vim.api.nvim_win_get_position(main_win)[2]
    assert(
        readme_base_col < readme_col and readme_col < main_base_col and main_base_col < main_col,
        ("split-diff pairs stay adjacent: %d < %d < %d < %d"):format(readme_base_col, readme_col, main_base_col, main_col)
    )

    -- <C-x> on src/extra.lua opens a horizontal split BELOW main_win.
    local extra_line = find_row_line(tab1, function(row)
        return row.kind == "file" and row.path == "src/extra.lua"
    end)
    focus_panel_row(tab1, extra_line)
    helpers.press_key("<C-x>")
    local extra_win = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(extra_win)):sub(-9) == "extra.lua", "<C-x> opens src/extra.lua")
    assert(
        vim.api.nvim_win_get_position(extra_win)[1] > vim.api.nvim_win_get_position(main_win)[1],
        "<C-x> opens horizontal split below anchor window"
    )

    -- Opening Conversation via <C-v> while split stream is visible keeps stream's left_win intact.
    close_all_review_tabs()
    local tab_stream = setup_multi_file_review({ mode = "split" })
    assert(vim.wait(2000, function()
        return stream_view.is_visible(tab_stream) and tab_stream.stream.left_win ~= nil and vim.api.nvim_win_is_valid(tab_stream.stream.left_win)
    end), "split stream visible")
    focus_panel_row(tab_stream, tab_stream.panel.conversation_line)
    helpers.press_key("<C-v>")
    assert(tab_stream.conversation ~= nil and vim.api.nvim_win_get_buf(vim.api.nvim_get_current_win()) == tab_stream.conversation.buf, "<C-v> opens conversation in split")
    assert(vim.api.nvim_win_is_valid(tab_stream.stream.left_win), "split stream left_win stays open beside conversation split")

    close_all_review_tabs()
end

local function test_closed_editor_noops_unsafe_path_last_editor_gv_and_custom_keys()
    local tab1, _, _, set_viewed_file = setup_multi_file_review({ mode = "unified" })

    -- 1. Closed editor fallback: <C-v> opens main editor beside sidebar.
    vim.api.nvim_win_close(main_window.find_existing(tab1), true)
    assert(main_window.find_existing(tab1) == nil, "editor closed")
    local readme_line = find_row_line(tab1, function(row)
        return row.kind == "file" and row.path == "README.md"
    end)
    focus_panel_row(tab1, readme_line)
    helpers.press_key("<C-v>")
    assert(#list_editor_windows(tab1) == 1, "<C-v> on closed editor opens single main editor window")
    local first_editor = list_editor_windows(tab1)[1]

    -- 2. Directory row and filter pill are no-ops for <C-t>, <C-v>, <C-x>.
    local dir_line = find_row_line(tab1, function(row)
        return row.kind == "dir" and row.path == "src"
    end)
    assert(dir_line ~= nil, "src directory row present")
    local tabs_before = #vim.api.nvim_list_tabpages()
    local editors_before = #list_editor_windows(tab1)
    for _, key in ipairs({ "<C-t>", "<C-v>", "<C-x>" }) do
        focus_panel_row(tab1, dir_line)
        helpers.press_key(key)
        assert(#vim.api.nvim_list_tabpages() == tabs_before and #list_editor_windows(tab1) == editors_before, key .. " on dir is a no-op")
    end

    -- 3. Unsafe worktree-escaping path reports error and creates zero tabs or splits.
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
    assert(#errors == 3, "unsafe path reported 3 errors, got " .. tostring(#errors))
    assert(#vim.api.nvim_list_tabpages() == tabs_before, "unsafe path created zero tabs")
    assert(#list_editor_windows(tab1) == editors_before, "unsafe path created zero splits")
    panel_view.render(tab1, tab1.view)

    -- 4. last_editor_win tracking and gv in multi-split editor.
    local main_lua_line = find_row_line(tab1, function(row)
        return row.kind == "file" and row.path == "src/main.lua"
    end)
    focus_panel_row(tab1, main_lua_line)
    helpers.press_key("<C-v>")
    local second_editor = vim.api.nvim_get_current_win()
    assert(second_editor ~= first_editor, "two editor windows open")

    -- Focus second_editor, then jump to sidebar and press <CR> on src/extra.lua -> replaces second_editor, leaving first_editor on README.md.
    vim.api.nvim_set_current_win(second_editor)
    local extra_line = find_row_line(tab1, function(row)
        return row.kind == "file" and row.path == "src/extra.lua"
    end)
    focus_panel_row(tab1, extra_line)
    helpers.press_key("<CR>")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(first_editor)):sub(-9) == "README.md", "first editor kept README.md")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(second_editor)):sub(-9) == "extra.lua", "<CR> replaced last_editor_win (second_editor)")

    -- Press gv inside first_editor (README.md) -> advances first_editor without touching second_editor.
    vim.api.nvim_set_current_win(first_editor)
    local viewed_payload = vim.deepcopy(tab1.view)
    viewed_payload.files[3].viewed = "VIEWED"
    viewed_payload.viewedCount = 1
    vim.fn.writefile({ vim.json.encode(viewed_payload) }, set_viewed_file)
    session.toggle_viewed_current()
    assert(vim.wait(2000, function()
        return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(first_editor)):sub(-8) == "main.lua"
    end), "gv advanced first_editor to next unviewed file")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(second_editor)):sub(-9) == "extra.lua", "gv left second_editor untouched")
    vim.fn.delete(set_viewed_file)

    close_all_review_tabs()

    -- 5. Custom and disabled config.keys.
    local custom_tab = setup_multi_file_review({
        mode = "unified",
        keys = {
            panel_open_tab = "T",
            panel_open_split = false,
        },
    })
    assert(helpers.has_buf_map(custom_tab.panel.buf, "n", "T"), "custom panel_open_tab key T bound")
    assert(not helpers.has_buf_map(custom_tab.panel.buf, "n", "<C-t>"), "default <C-t> not bound when overridden")
    assert(not helpers.has_buf_map(custom_tab.panel.buf, "n", "<C-x>"), "disabled panel_open_split not bound")
    close_all_review_tabs()
end

test_ctrl_t_opens_file_summary_and_conversation_in_new_tab_with_fresh_agent()
test_vsplit_hsplit_split_diff_adjacency_and_stream_coexistence()
test_closed_editor_noops_unsafe_path_last_editor_gv_and_custom_keys()

print("panel_open_targets_spec: ok")
