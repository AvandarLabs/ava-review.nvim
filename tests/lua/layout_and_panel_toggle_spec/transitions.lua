-- Automatic width reconciliation across panel/editor/agent transitions and
-- `:AvaReview panel` / `gP` toggling.
local function assert_wide_topology_widths(layout)
    local cases = {
        { label = "all three", has_panel = true, has_editor = true, has_agent = true, panel = 44, fix_panel = true, agent = 60, fix_agent = true },
        { label = "panel+agent", has_panel = true, has_editor = false, has_agent = true, panel = 44, fix_panel = true, agent = nil, fix_agent = false },
        { label = "editor+agent", has_panel = false, has_editor = true, has_agent = true, panel = nil, fix_panel = false, agent = 60, fix_agent = true },
        { label = "panel+editor", has_panel = true, has_editor = true, has_agent = false, panel = 44, fix_panel = true, agent = nil, fix_agent = false },
        { label = "panel only", has_panel = true, has_editor = false, has_agent = false, panel = nil, fix_panel = false, agent = nil, fix_agent = false },
    }
    for _, case in ipairs(cases) do
        local result = layout.create_layout_widths_from_state({
            has_panel = case.has_panel,
            has_editor = case.has_editor,
            has_agent = case.has_agent,
            total_columns = 180,
            panel_width = 44,
            agent_width = 60,
        })
        assert(result.panel_width == case.panel and result.should_fix_panel_width == case.fix_panel, case.label .. ": panel")
        assert(result.agent_width == case.agent and result.should_fix_agent_width == case.fix_agent, case.label .. ": agent")
    end
end

local function test_create_layout_widths_from_state_respects_panel_main_and_agent_bounds(layout)
    assert_wide_topology_widths(layout)
    local narrow = layout.create_layout_widths_from_state({
        has_panel = true,
        has_editor = true,
        has_agent = true,
        total_columns = 75,
        panel_width = 44,
        agent_width = 40,
    })
    assert(narrow.panel_width >= 15 and narrow.agent_width >= 15, "narrow: side widths stay usable")
    assert(75 - narrow.panel_width - narrow.agent_width - 2 >= 20, "narrow: editor keeps >= 20 cols")
end

local function find_panel_file_line(review, target_path)
    for line, path in pairs(review.panel.paths) do
        if path == target_path then
            return line
        end
    end
    return nil
end

local function test_panel_and_agent_resize_automatically_across_window_open_and_close_transitions(context)
    local review = context.setup_session()
    local main_window, panel_view = require("ava-review.views.main_window"), context.panel_view

    local initial_editor_window = main_window.find(review)
    vim.api.nvim_win_close(initial_editor_window, true)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) > 100
    end), "panel expands when main window closes")

    local file_line = find_panel_file_line(review, "README.md")
    assert(file_line ~= nil, "README.md found in panel")
    vim.api.nvim_set_current_win(review.panel.win)
    vim.api.nvim_win_set_cursor(review.panel.win, { file_line, 0 })
    panel_view.open_file_under_cursor(review)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) == 40
    end), "panel snaps back to 40 when file opens")

    local agent_window, agent_buffer = context.attach_fake_agent(review, "vertical")
    assert(vim.api.nvim_win_get_width(review.panel.win) == 40 and vim.api.nvim_win_get_width(agent_window) == 50)
    assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_window, scope = "local" }) == true)

    local editor_window = main_window.find(review)
    vim.api.nvim_win_close(editor_window, true)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) == 40
            and vim.api.nvim_win_get_width(agent_window) >= 120
            and vim.api.nvim_get_option_value("winfixwidth", { win = agent_window, scope = "local" }) == false
    end), "closing editor lets AI take main width while sidebar stays 40")

    vim.api.nvim_set_current_win(review.panel.win)
    vim.api.nvim_win_set_cursor(review.panel.win, { file_line, 0 })
    panel_view.open_file_under_cursor(review)
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(review.panel.win) == 40
            and vim.api.nvim_win_get_width(agent_window) == 50
            and vim.api.nvim_get_option_value("winfixwidth", { win = agent_window, scope = "local" }) == true
    end), "reopening file restores sidebar=40 and agent=50")

    context.close_fake_agent(review, agent_window, agent_buffer)
    context.session.close_current()
    context.ava_review.setup({})
end

local function test_manual_panel_resize_persists_when_tab_topology_is_unchanged(context)
    local review = context.setup_session()
    vim.api.nvim_win_set_width(review.panel.win, 54)
    context.layout.reconcile(review)
    assert(vim.api.nvim_win_get_width(review.panel.win) == 54, "manual resize preserved when topology unchanged")
    context.session.close_current()
    context.ava_review.setup({})
end

local function read_panel_text(review)
    return table.concat(vim.api.nvim_buf_get_lines(review.panel.buf, 0, -1, false), "\n")
end

local function test_panel_toggle_preserves_collapsed_dirs_and_applies_sync_updates_on_reopen(context)
    local review = context.setup_session()
    local helpers, panel_view, session = context.helpers, context.panel_view, context.session
    local main_window = require("ava-review.views.main_window")
    local agent_window, agent_buffer = context.attach_fake_agent(review, "vertical")

    review.view.files = {
        { path = "README.md", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
        { path = "src/main.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0 },
    }
    review.view.tree = { { depth = 0, name = "README.md", file = 0 }, { depth = 0, name = "src/" }, { depth = 1, name = "main.lua", file = 1 } }
    review.view.collapsedDirs = { "src" }
    panel_view.render(review, review.view)
    assert(read_panel_text(review):find("main.lua", 1, true) == nil, "main.lua hidden while src is collapsed")

    session.panel_current()
    assert(not panel_view.is_open(review), "panel closed by :AvaReview panel")
    assert(vim.wait(1000, function()
        return vim.api.nvim_win_get_width(agent_window) == 50 and vim.api.nvim_win_get_width(main_window.find(review)) >= 120
    end), "editor takes main width and AI stays 50 when sidebar closed")

    vim.api.nvim_set_current_win(main_window.find(review))
    helpers.press_key("gP")
    assert(vim.wait(1000, function()
        return panel_view.is_open(review) and vim.api.nvim_win_get_width(review.panel.win) == 40
    end), "gP reopens sidebar at width 40")
    assert(read_panel_text(review):find("main.lua", 1, true) == nil and vim.api.nvim_win_get_width(agent_window) == 50)

    session.panel_current()
    local expanded = vim.deepcopy(review.view)
    expanded.collapsedDirs = nil
    session.show(review, expanded)
    helpers.press_key("gP")
    assert(vim.wait(1000, function()
        return panel_view.is_open(review) and read_panel_text(review):find("main.lua", 1, true) ~= nil
    end), "a sync while sidebar is closed expands src and shows main.lua on reopen")

    context.close_fake_agent(review, agent_window, agent_buffer)
    session.close_current()
    context.ava_review.setup({})
end

local function test_panel_toggle_reports_error_and_keeps_panel_open_when_sole_window(context)
    local review = context.setup_session()
    local main_window, panel_view, session = require("ava-review.views.main_window"), context.panel_view, context.session

    vim.api.nvim_win_close(main_window.find(review), true)
    local errors = {}
    local ava_review_notify = require("ava-review.notify")
    ava_review_notify.set_listener(function(kind, message)
        if kind == "error" then
            errors[#errors + 1] = message
        end
    end)
    session.panel_current()
    ava_review_notify.set_listener(nil)
    assert(panel_view.is_open(review), "panel stays open when it is the last window")
    assert(#errors >= 1, "closing last window reports an error")

    session.close_current()
    context.ava_review.setup({})
end

return function(context)
    test_create_layout_widths_from_state_respects_panel_main_and_agent_bounds(context.layout)
    test_panel_and_agent_resize_automatically_across_window_open_and_close_transitions(context)
    test_manual_panel_resize_persists_when_tab_topology_is_unchanged(context)
    test_panel_toggle_preserves_collapsed_dirs_and_applies_sync_updates_on_reopen(context)
    test_panel_toggle_reports_error_and_keeps_panel_open_when_sole_window(context)
end
