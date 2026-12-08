-- Specs for diff sidebar open-target shortcuts (<C-t> new tab, <C-v> vsplit,
-- <C-x> hsplit), last_editor_win tracking, split-diff adjacency with
-- splitright/splitbelow=false, closed-editor fallback, unsafe path rejection,
-- gv in multi-split editors (including split-diff base windows), and custom keys.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local agent = require("ava-review.agent")
local ava_review = require("ava-review")
local main_window = require("ava-review.views.main_window")
local notify = require("ava-review.notify")
local panel_view = require("ava-review.views.panel")
local session = require("ava-review.session")
local stream_view = require("ava-review.views.stream")
local view_mode = require("ava-review.view_mode")

local fake_engine = root .. "/tests/lua/fixtures/fake_engine.sh"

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

local function setup_multi_file_review(review_options)
    local options = review_options or {}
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

    local setup_options = {
        binary = fake_engine,
        claude_cmd = helpers.create_fake_agent_script(vim.fn.tempname()),
        panel_width = 40,
        agent_width = 50,
        agent_load_toggleterm = false,
        view = options.mode or "unified",
        keys = options.keys,
    }
    ava_review.setup(setup_options)
    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local tab1 = session.current()
    assert(vim.wait(3000, function()
        return tab1.ready == true and tab1.view.pr ~= nil and tab1.panel ~= nil and tab1.stream ~= nil and tab1.stream.layout ~= nil
    end), "tab1 initialized")
    session.show_panel_only(tab1, create_rich_view(tab1.view))
    return tab1, engine_log, worktree, set_viewed_file
end

local function reset_review_tabs()
    helpers.close_all_review_tabs(session)
    ava_review.setup({})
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
    local editor_windows = {}
    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(tab_session.tab)) do
        if not main_window.is_side(tab_session, window) then
            editor_windows[#editor_windows + 1] = window
        end
    end
    return editor_windows
end

local function test_ctrl_t_opens_file_with_cloned_width_filter_and_fresh_agent()
    local tab1, engine_log = setup_multi_file_review({ mode = "unified" })
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    tab1.view.files[2].viewed = "VIEWED"
    tab1.panel_hide_viewed = true
    panel_view.render(tab1, tab1.view)
    agent.ensure_open(tab1, nil, { focus = false })
    assert(vim.wait(3000, function() return agent.has_live_agent(tab1) and agent.is_open(tab1) end), "Tab 1 opened agent")
    vim.api.nvim_win_set_width(tab1.panel.win, 54)

    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/main.lua" end))
    helpers.press_key("<C-t>")

    local tab2 = session.current()
    local tab2_editor = main_window.find_existing(tab2)
    assert(tab2 ~= tab1 and tab2.core == tab1.core and vim.api.nvim_get_current_win() == tab2_editor)
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tab2_editor)):sub(-8) == "main.lua")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window.find_existing(tab1))):sub(-9) == "README.md")
    local tab2_panel_text = table.concat(vim.api.nvim_buf_get_lines(tab2.panel.buf, 0, -1, false), "\n")
    assert(tab2_panel_text:find("filter: [u] unviewed only", 1, true) ~= nil, "cloned panel shows unviewed-only filter")
    assert(tab2_panel_text:find("extra.lua", 1, true) == nil and tab2_panel_text:find("main.lua", 1, true) ~= nil, "cloned panel hides viewed files")
    assert(vim.wait(3000, function() return agent.has_live_agent(tab2) and agent.is_open(tab2) end), "<C-t> opens fresh agent")
    assert(tab2.agent.buf ~= tab1.agent.buf and helpers.read_requests(engine_log, "prepareAgentLaunch")[2].params.fresh == true)
    assert(vim.api.nvim_win_get_width(tab2.panel.win) == 54, "<C-t> preserves sidebar width 54")
    reset_review_tabs()
end

local function test_ctrl_t_opens_summary_and_conversation_in_new_tab()
    local tab1 = setup_multi_file_review({ mode = "unified" })
    focus_panel_row(tab1, tab1.panel.summary_line)
    helpers.press_key("<C-t>")
    local tab_summary = session.current()
    assert(tab_summary.core == tab1.core and vim.api.nvim_get_current_buf() == tab_summary.conversation.buf)

    focus_panel_row(tab1, tab1.panel.conversation_line)
    helpers.press_key("<C-t>")
    local tab_conversation = session.current()
    assert(tab_conversation.core == tab1.core and vim.api.nvim_get_current_buf() == tab_conversation.conversation.buf)
    reset_review_tabs()
end

local function test_vsplit_keeps_split_diff_pairs_adjacent_when_splitright_is_false()
    local tab1 = setup_multi_file_review({ mode = "split" })
    vim.o.splitright, vim.o.splitbelow = false, false

    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local readme_window = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[readme_window] ~= nil end), "README.md split diff opened")
    local readme_base_window = tab1.diff.splits[readme_window].base_win

    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/main.lua" end))
    helpers.press_key("<C-v>")
    local main_window_handle = vim.api.nvim_get_current_win()
    assert(vim.wait(2000, function() return tab1.diff.splits[main_window_handle] ~= nil end), "main.lua split diff opened")
    local readme_base_column = vim.api.nvim_win_get_position(readme_base_window)[2]
    local readme_column = vim.api.nvim_win_get_position(readme_window)[2]
    local main_base_column = vim.api.nvim_win_get_position(tab1.diff.splits[main_window_handle].base_win)[2]
    local main_column = vim.api.nvim_win_get_position(main_window_handle)[2]
    assert(readme_base_column < readme_column and readme_column < main_base_column and main_base_column < main_column)
    reset_review_tabs()
end

local function test_hsplit_opens_below_anchor_when_splitbelow_is_false()
    local tab1 = setup_multi_file_review({ mode = "split" })
    vim.o.splitright, vim.o.splitbelow = false, false
    main_window.edit(tab1, main_window.find(tab1), "src/main.lua")
    local main_window_handle = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[main_window_handle] ~= nil end), "main.lua split diff opened")

    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/extra.lua" end))
    helpers.press_key("<C-x>")
    local extra_window = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_win_get_position(extra_window)[1] > vim.api.nvim_win_get_position(main_window_handle)[1], "<C-x> opens below anchor")
    reset_review_tabs()
end

local function test_vsplit_conversation_preserves_split_stream_left_window()
    local tab_stream = setup_multi_file_review({ mode = "split" })
    assert(vim.wait(2000, function() return stream_view.is_visible(tab_stream) and vim.api.nvim_win_is_valid(tab_stream.stream.left_win) end))
    focus_panel_row(tab_stream, tab_stream.panel.conversation_line)
    helpers.press_key("<C-v>")
    assert(vim.api.nvim_get_current_buf() == tab_stream.conversation.buf and vim.api.nvim_win_is_valid(tab_stream.stream.left_win))
    reset_review_tabs()
end

local function test_vsplit_opens_main_editor_when_no_editor_window_exists()
    local tab1 = setup_multi_file_review({ mode = "unified" })
    vim.api.nvim_win_close(main_window.find_existing(tab1), true)
    local readme_line = find_row_line(tab1, function(row) return row.kind == "file" and row.path == "README.md" end)
    focus_panel_row(tab1, readme_line)
    helpers.press_key("<C-v>")
    assert(#list_editor_windows(tab1) == 1, "<C-v> opens main editor when editor is closed")
    reset_review_tabs()
end

local function test_open_target_shortcuts_are_noops_on_directory_rows()
    local tab1 = setup_multi_file_review({ mode = "unified" })
    local directory_line = find_row_line(tab1, function(row) return row.kind == "dir" and row.path == "src" end)
    local tabs_before, editors_before = #vim.api.nvim_list_tabpages(), #list_editor_windows(tab1)
    for _, key in ipairs({ "<C-t>", "<C-v>", "<C-x>" }) do
        focus_panel_row(tab1, directory_line)
        helpers.press_key(key)
        assert(#vim.api.nvim_list_tabpages() == tabs_before and #list_editor_windows(tab1) == editors_before)
    end
    reset_review_tabs()
end

local function test_open_target_shortcuts_reject_unsafe_paths_with_error_without_opening_windows()
    local tab1 = setup_multi_file_review({ mode = "unified" })
    local readme_line = find_row_line(tab1, function(row) return row.kind == "file" and row.path == "README.md" end)
    local tabs_before, editors_before = #vim.api.nvim_list_tabpages(), #list_editor_windows(tab1)
    tab1.panel.paths[readme_line] = "../outside.txt"
    tab1.panel.rows[readme_line].path = "../outside.txt"
    local errors = {}
    notify.set_listener(function(kind, message)
        if kind == "error" then
            errors[#errors + 1] = message
        end
    end)
    for _, key in ipairs({ "<C-t>", "<C-v>", "<C-x>" }) do
        focus_panel_row(tab1, readme_line)
        helpers.press_key(key)
    end
    notify.set_listener(nil)
    notify.clear()
    assert(#errors == 3 and #vim.api.nvim_list_tabpages() == tabs_before and #list_editor_windows(tab1) == editors_before)
    reset_review_tabs()
end

local function test_enter_in_panel_replaces_last_focused_editor_window()
    local tab1 = setup_multi_file_review({ mode = "split" })
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local first_editor = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[first_editor] ~= nil end))
    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/main.lua" end))
    helpers.press_key("<C-v>")
    local second_editor = vim.api.nvim_get_current_win()

    vim.api.nvim_set_current_win(second_editor)
    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/extra.lua" end))
    helpers.press_key("<CR>")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(first_editor)):sub(-9) == "README.md")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(second_editor)):sub(-9) == "extra.lua")
    reset_review_tabs()
end

local function test_toggle_viewed_from_split_base_window_advances_its_paired_editor()
    local tab1, _, _, set_viewed_file = setup_multi_file_review({ mode = "split" })
    main_window.edit(tab1, main_window.find(tab1), "README.md")
    local first_editor = main_window.find_existing(tab1)
    assert(vim.wait(2000, function() return tab1.diff.splits[first_editor] ~= nil end))
    focus_panel_row(tab1, find_row_line(tab1, function(row) return row.kind == "file" and row.path == "src/extra.lua" end))
    helpers.press_key("<C-v>")
    local second_editor = vim.api.nvim_get_current_win()

    vim.api.nvim_set_current_win(tab1.diff.splits[first_editor].base_win)
    local viewed_payload = vim.deepcopy(tab1.view)
    viewed_payload.files[3].viewed, viewed_payload.viewedCount = "VIEWED", 1
    vim.fn.writefile({ vim.json.encode(viewed_payload) }, set_viewed_file)
    session.toggle_viewed_current()
    assert(vim.wait(2000, function()
        return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(first_editor)):sub(-8) == "main.lua"
    end), "gv from base_win advanced paired first_editor")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(second_editor)):sub(-9) == "extra.lua")
    vim.fn.delete(set_viewed_file)
    reset_review_tabs()
end

local function test_custom_panel_open_keys_override_and_disable_default_mappings()
    local custom_tab = setup_multi_file_review({ mode = "unified", keys = { panel_open_tab = "T", panel_open_split = false } })
    assert(helpers.has_buffer_map(custom_tab.panel.buf, "n", "T") and not helpers.has_buffer_map(custom_tab.panel.buf, "n", "<C-t>"))
    assert(not helpers.has_buffer_map(custom_tab.panel.buf, "n", "<C-x>"))
    reset_review_tabs()
end

local function test_guide_row_opens_and_clones_without_changing_tree_order()
    local tab = setup_multi_file_review({ mode = "unified" })
    assert(tab.panel.guide_line == nil)
    local original = vim.deepcopy(tab.view.tree)
    tab.view.companion = { reviewDir = "/review", hasAny = true, artifacts = {} }
    panel_view.render(tab, tab.view)
    assert(tab.panel.guide_line and tab.panel.rows[tab.panel.guide_line].kind == "guide")
    assert(vim.deep_equal(original, tab.view.tree))
    focus_panel_row(tab, tab.panel.guide_line)
    helpers.press_key("<C-v>")
    assert(tab.guide and vim.api.nvim_get_current_buf() == tab.guide.buf)
    focus_panel_row(tab, tab.panel.guide_line)
    helpers.press_key("<C-t>")
    local sibling = session.current()
    assert(sibling.core == tab.core and sibling.guide.buf ~= tab.guide.buf)
    assert(vim.api.nvim_get_current_buf() == sibling.guide.buf)
    vim.cmd.tabnew()
    assert(vim.wait(1000, function()
        local clone = session.current()
        return clone and clone ~= sibling and clone.guide and clone.guide.buf ~= sibling.guide.buf
    end), "tabnew clones the guide into its own read-only buffer")
    reset_review_tabs()
end

test_guide_row_opens_and_clones_without_changing_tree_order()
test_ctrl_t_opens_file_with_cloned_width_filter_and_fresh_agent()
test_ctrl_t_opens_summary_and_conversation_in_new_tab()
test_vsplit_keeps_split_diff_pairs_adjacent_when_splitright_is_false()
test_hsplit_opens_below_anchor_when_splitbelow_is_false()
test_vsplit_conversation_preserves_split_stream_left_window()
test_vsplit_opens_main_editor_when_no_editor_window_exists()
test_open_target_shortcuts_are_noops_on_directory_rows()
test_open_target_shortcuts_reject_unsafe_paths_with_error_without_opening_windows()
test_enter_in_panel_replaces_last_focused_editor_window()
test_toggle_viewed_from_split_base_window_advances_its_paired_editor()
test_custom_panel_open_keys_override_and_disable_default_mappings()

print("panel_open_targets_spec: ok")
