-- Pointer and mouse interaction specs for the command palette and wizard step menus.
local function with_mock_mouse(wizard, run_test)
    local original_getmousepos = vim.fn.getmousepos
    local is_ok, test_error = pcall(run_test)
    vim.fn.getmousepos = original_getmousepos
    wizard.close()
    assert(is_ok, tostring(test_error))
end

local function create_view_mode_command(on_execute)
    return {
        id = "mode",
        label = "Switch Mode",
        help = "Pick a mode.",
        steps = {
            {
                id = "mode",
                kind = "select",
                label = "Mode",
                help = "Choose view mode.",
                options = {
                    { value = "unified", label = "Unified", badge = "[unified]", help = "Single column." },
                    { value = "split", label = "Split", badge = "[split]", help = "Two columns." },
                },
            },
        },
        execute = on_execute,
    }
end

local function test_palette_clicks_activate_commands_run_footer_actions_and_close_outside(context)
    local helpers, wizard = context.helpers, context.wizard
    local executed_calls = {}
    local commands = context.create_palette_commands(executed_calls)
    with_mock_mouse(wizard, function()
        wizard.open_palette(commands, { has_session = true })
        local results_window = helpers.palette_results_window()
        local sync_line = helpers.find_line_number(helpers.palette_results_lines(), "Sync with GitHub")
        assert(sync_line ~= nil, "found Sync with GitHub row")
        vim.fn.getmousepos = function() return { winid = results_window, line = sync_line, column = 5 } end
        helpers.press_key("i<LeftMouse>")
        assert(wizard.is_open() == false, "Insert-mode click on results row activates command and closes palette")
        assert(#executed_calls == 1 and executed_calls[1].id == "sync", "clicked sync command executed")

        wizard.open_palette(commands, { has_session = true })
        local prompt_window = helpers.current_floating_window()
        local prompt_buffer = vim.api.nvim_win_get_buf(prompt_window)
        results_window = helpers.palette_results_window()
        helpers.press_key("isyn<Esc>")
        vim.wait(50, function() return helpers.palette_results_text():find("Open Pull Request", 1, true) == nil end)
        local lines = helpers.palette_results_lines()
        local footer_line = #lines
        local clear_column = lines[footer_line]:find("[C-u] clear", 1, true)
        assert(clear_column ~= nil, "found [C-u] clear token in palette footer")
        vim.fn.getmousepos = function() return { winid = results_window, line = footer_line, column = clear_column + 2 } end
        helpers.press_key("<LeftMouse>")
        assert(vim.api.nvim_buf_get_lines(prompt_buffer, 0, -1, false)[1] == "", "clicking [C-u] clear empties prompt")

        lines = helpers.palette_results_lines()
        footer_line = #lines
        local close_column = lines[footer_line]:find("[C-c/Esc] close", 1, true)
        assert(close_column ~= nil, "found [C-c/Esc] close token in palette footer")
        vim.fn.getmousepos = function() return { winid = results_window, line = footer_line, column = close_column + 1 } end
        helpers.press_key("<LeftMouse>")
        assert(wizard.is_open() == false, "clicking [C-c/Esc] close closes palette")

        wizard.open_palette(commands, { has_session = true })
        vim.fn.getmousepos = function() return { winid = 999999, line = 1, column = 1 } end
        helpers.press_key("<LeftMouse>")
        assert(wizard.is_open() == false, "clicking outside palette closes it")
    end)
end

local function test_wizard_menu_clicks_select_options_run_footer_actions_and_close_outside(context)
    local helpers, wizard = context.helpers, context.wizard
    local commands = context.create_palette_commands({})
    with_mock_mouse(wizard, function()
        local stepped_answers = nil
        local multi_command = create_view_mode_command(function(answers) stepped_answers = answers end)
        wizard.open_command(multi_command, {}, {}, {
            can_return_to_palette = true,
            palette_commands = commands,
            palette_index = 1,
        })
        local step_window = helpers.current_floating_window()
        local step_lines = helpers.current_lines()
        local split_line = helpers.find_line_number(step_lines, "Split")
        assert(split_line ~= nil, "found Split option line")
        vim.fn.getmousepos = function() return { winid = step_window, line = split_line, column = 4 } end
        helpers.press_key("<LeftMouse>")
        assert(wizard.is_open() == false, "clicking step option completes single-step wizard")
        assert(stepped_answers ~= nil and stepped_answers.mode == "split", "clicked option value committed")

        wizard.open_command(multi_command, {}, { has_session = true }, {
            can_return_to_palette = true,
            palette_commands = commands,
            palette_index = 1,
        })
        step_window = helpers.current_floating_window()
        step_lines = helpers.current_lines()
        local step_footer_line = #step_lines
        local back_column = step_lines[step_footer_line]:find("[h] palette", 1, true)
        assert(back_column ~= nil, "found [h] palette token in step footer")
        vim.fn.getmousepos = function() return { winid = step_window, line = step_footer_line, column = back_column + 1 } end
        helpers.press_key("<LeftMouse>")
        assert(wizard.is_open() == true and helpers.palette_results_window() ~= nil, "clicking [h] palette returns")

        wizard.open_command(multi_command, {}, {})
        vim.fn.getmousepos = function() return { winid = 999999, line = 1, column = 1 } end
        helpers.press_key("<LeftMouse>")
        assert(wizard.is_open() == false, "clicking outside wizard menu closes it")
    end)
end

return function(context)
    test_palette_clicks_activate_commands_run_footer_actions_and_close_outside(context)
    test_wizard_menu_clicks_select_options_run_footer_actions_and_close_outside(context)
end
