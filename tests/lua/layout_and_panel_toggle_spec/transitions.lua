-- Automatic width reconciliation across panel/editor/agent transitions and
-- `:Jpr panel` / `gP` toggling.
return function(context)
    local helpers = context.helpers
    local jpr = context.jpr
    local layout = context.layout
    local panel_view = context.panel_view
    local session = context.session

    local function test_create_layout_widths_from_state_respects_panel_main_and_agent_bounds()
        local all_three = layout.create_layout_widths_from_state({
            has_panel = true,
            has_editor = true,
            has_agent = true,
            total_columns = 180,
            panel_width = 44,
            agent_width = 60,
        })
        assert(all_three.panel_width == 44 and all_three.should_fix_panel_width == true, "all three: panel fixed at 44")
        assert(all_three.agent_width == 60 and all_three.should_fix_agent_width == true, "all three: agent fixed at 60")

        local panel_and_agent = layout.create_layout_widths_from_state({
            has_panel = true,
            has_editor = false,
            has_agent = true,
            total_columns = 180,
            panel_width = 44,
            agent_width = 60,
        })
        assert(panel_and_agent.panel_width == 44 and panel_and_agent.should_fix_panel_width == true, "panel+agent: panel fixed at 44")
        assert(panel_and_agent.agent_width == nil and panel_and_agent.should_fix_agent_width == false, "panel+agent: agent expands to main width")

        local editor_and_agent = layout.create_layout_widths_from_state({
            has_panel = false,
            has_editor = true,
            has_agent = true,
            total_columns = 180,
            panel_width = 44,
            agent_width = 60,
        })
        assert(editor_and_agent.panel_width == nil and editor_and_agent.should_fix_panel_width == false, "editor+agent: no panel")
        assert(editor_and_agent.agent_width == 60 and editor_and_agent.should_fix_agent_width == true, "editor+agent: agent fixed at 60")

        local panel_and_editor = layout.create_layout_widths_from_state({
            has_panel = true,
            has_editor = true,
            has_agent = false,
            total_columns = 180,
            panel_width = 44,
            agent_width = 60,
        })
        assert(panel_and_editor.panel_width == 44 and panel_and_editor.should_fix_panel_width == true, "panel+editor: panel fixed at 44")
        assert(panel_and_editor.agent_width == nil and panel_and_editor.should_fix_agent_width == false, "panel+editor: no agent")

        local panel_only = layout.create_layout_widths_from_state({
            has_panel = true,
            has_editor = false,
            has_agent = false,
            total_columns = 180,
            panel_width = 44,
            agent_width = 60,
        })
        assert(panel_only.panel_width == nil and panel_only.should_fix_panel_width == false, "panel only: unfixed")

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

    local function test_layout_transitions_resize_windows_and_toggle_panel_cleanly()
        local review = context.setup_session()
        local main_window = require("jpr.views.main_window")

        -- 1. Close main window -> panel expands; reopen file from panel -> panel snaps back to 40.
        local main_win = main_window.find(review)
        vim.api.nvim_win_close(main_win, true)
        assert(vim.wait(1000, function()
            return vim.api.nvim_win_get_width(review.panel.win) > 100
        end), "panel expands when main window closes")

        local file_line = nil
        for line, path in pairs(review.panel.paths) do
            if path == "README.md" then
                file_line = line
                break
            end
        end
        assert(file_line ~= nil, "README.md found in panel")
        vim.api.nvim_set_current_win(review.panel.win)
        vim.api.nvim_win_set_cursor(review.panel.win, { file_line, 0 })
        panel_view.open_file_under_cursor(review)
        assert(vim.wait(1000, function()
            return vim.api.nvim_win_get_width(review.panel.win) == 40
        end), "panel snaps back to 40 when file opens, got " .. tostring(vim.api.nvim_win_get_width(review.panel.win)))

        -- 2. Open vertical AI agent alongside sidebar + editor -> both at side widths.
        local agent_win, agent_buf = context.attach_fake_agent(review, "vertical")
        assert(vim.api.nvim_win_get_width(review.panel.win) == 40, "sidebar width 40 with all 3 open")
        assert(vim.api.nvim_win_get_width(agent_win) == 50, "agent width 50 with all 3 open")
        assert(vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true, "agent winfixwidth true with editor open")

        -- 3. Close editor while sidebar + AI are open -> sidebar stays 40, AI takes main width (~139).
        local editor_win = main_window.find(review)
        vim.api.nvim_win_close(editor_win, true)
        assert(vim.wait(1000, function()
            return vim.api.nvim_win_get_width(review.panel.win) == 40
                and vim.api.nvim_win_get_width(agent_win) >= 120
                and vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == false
        end), "closing editor lets AI take main width while sidebar stays 40")

        -- 4. Reopen file from panel -> editor returns in middle, sidebar=40, AI=50.
        vim.api.nvim_set_current_win(review.panel.win)
        vim.api.nvim_win_set_cursor(review.panel.win, { file_line, 0 })
        panel_view.open_file_under_cursor(review)
        assert(vim.wait(1000, function()
            return vim.api.nvim_win_get_width(review.panel.win) == 40
                and vim.api.nvim_win_get_width(agent_win) == 50
                and vim.api.nvim_get_option_value("winfixwidth", { win = agent_win, scope = "local" }) == true
        end), "reopening file restores sidebar=40 and agent=50")

        -- 5. Manual resize is preserved while topology stays unchanged.
        vim.api.nvim_win_set_width(review.panel.win, 54)
        layout.reconcile(review)
        assert(vim.api.nvim_win_get_width(review.panel.win) == 54, "manual resize preserved when topology unchanged")

        -- 6. Toggle sidebar closed with `:Jpr panel` -> editor takes main width, AI stays 50.
        review.view.collapsedDirs = { "src" }
        panel_view.render(review, review.view)
        session.panel_current()
        assert(not panel_view.is_open(review), "panel closed by :Jpr panel")
        assert(vim.wait(1000, function()
            local active_editor = main_window.find(review)
            return vim.api.nvim_win_get_width(agent_win) == 50 and vim.api.nvim_win_get_width(active_editor) >= 120
        end), "editor takes main width and AI stays 50 when sidebar closed")

        -- 7. Reopen sidebar via `gP` -> returns on far left at 40, preserving collapsed_dirs.
        local active_editor = main_window.find(review)
        vim.api.nvim_set_current_win(active_editor)
        helpers.press_key("gP")
        assert(vim.wait(1000, function()
            return panel_view.is_open(review) and vim.api.nvim_win_get_width(review.panel.win) == 40
        end), "gP reopens sidebar at width 40")
        assert(review.panel.collapsed_dirs["src"] == true, "collapsed_dirs preserved across close/reopen")
        assert(vim.api.nvim_win_get_width(agent_win) == 50, "agent stays 50 after sidebar reopens")

        session.panel_current()
        assert(not panel_view.is_open(review), "sidebar closed before a sync")
        local expanded = vim.deepcopy(review.view)
        expanded.collapsedDirs = nil
        require("jpr.session").show(review, expanded)
        helpers.press_key("gP")
        assert(vim.wait(1000, function()
            return panel_view.is_open(review) and review.panel.collapsed_dirs["src"] == nil
        end), "a sync while the sidebar is closed expands src on reopen")

        -- 8. Cannot close sidebar when it is the only window in the tab.
        context.close_fake_agent(review, agent_win, agent_buf)
        vim.api.nvim_win_close(active_editor, true)
        local errors = {}
        local jpr_notify = require("jpr.notify")
        jpr_notify.set_listener(function(kind, msg)
            if kind == "error" then
                errors[#errors + 1] = msg
            end
        end)
        session.panel_current()
        jpr_notify.set_listener(nil)
        assert(panel_view.is_open(review), "panel stays open when it is the last window")
        assert(#errors >= 1, "closing last window reports an error")

        session.close_current()
        jpr.setup({})
    end

    test_create_layout_widths_from_state_respects_panel_main_and_agent_bounds()
    test_layout_transitions_resize_windows_and_toggle_panel_cleanly()
end
