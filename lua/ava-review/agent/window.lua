-- Window layout, sizing, and styling helpers for the coding-agent terminal
-- across vertical splits, horizontal splits, centered floats, and breakout tabs.
local command = require("ava-review.agent.command")
local window_util = require("ava-review.tui.wizard.window")

local M = {}

--- Computes the vertical split width in columns from `config` and optional
--- `total_columns` (defaulting to `vim.o.columns`).
function M.get_vertical_width(config, total_columns)
    local columns = (type(total_columns) == "number" and total_columns > 0) and total_columns or vim.o.columns
    local configured = type(config) == "table" and config.agent_width or nil
    if type(configured) == "number" and configured > 0 then
        return math.min(math.floor(configured), math.max(20, columns - 10))
    end
    local max_width = math.max(20, columns - 20)
    local target_width = math.max(60, math.floor(columns * 0.4))
    return math.min(target_width, max_width)
end

--- Returns the target horizontal split height in rows for an agent terminal
--- split given optional `total_lines` (defaulting to `vim.o.lines`), clamped
--- safely for short terminals. Used when opening and resetting horizontal
--- agent splits.
function M.get_horizontal_height(total_lines)
    local lines = (type(total_lines) == "number" and total_lines > 0) and total_lines or vim.o.lines
    local max_height = math.max(5, lines - 6)
    local target_height = math.max(15, math.floor(lines * 0.3))
    return math.min(target_height, max_height)
end

local function find_rightmost_window(session)
    local main_window = require("ava-review.views.main_window")
    local best_normal, best_normal_column = nil, -1
    local best_any, best_any_column = nil, -1
    for _, window_id in ipairs(vim.api.nvim_tabpage_list_wins(session.tab)) do
        local window_config = vim.api.nvim_win_get_config(window_id)
        if not window_config.relative or window_config.relative == "" then
            local column = vim.api.nvim_win_get_position(window_id)[2]
            if column > best_any_column then
                best_any, best_any_column = window_id, column
            end
            if not main_window.is_side(session, window_id) and column > best_normal_column then
                best_normal, best_normal_column = window_id, column
            end
        end
    end
    return best_normal or best_any
end

local function style_agent_window(window_id, direction)
    local function set_local(name, value)
        vim.api.nvim_set_option_value(name, value, { win = window_id, scope = "local" })
    end
    set_local("number", false)
    set_local("relativenumber", false)
    set_local("signcolumn", "no")
    if direction == "vertical" then
        vim.w[window_id].ava_review_side = true
        vim.w[window_id].ava_review_agent_vertical = true
        set_local("winfixwidth", true)
    elseif direction == "horizontal" then
        vim.w[window_id].ava_review_side = true
        vim.w[window_id].ava_review_agent_horizontal = true
        set_local("winfixheight", true)
    end
end

local function build_float_footer_from_config(config)
    local keys = type(config) == "table" and type(config.keys) == "table" and config.keys or {}
    local toggle_key = keys.toggle_agent
    if type(toggle_key) == "string" and toggle_key ~= "" then
        return (" :q / %s hide without quitting "):format(toggle_key)
    end
    return " :q hides without quitting "
end

local function open_float_window(buffer_id, kind, config)
    local width, height = window_util.get_terminal_float_dimensions(72)
    local label = command.agent_kind_to_display_name(kind)
    local title = (" Ava Review · %s "):format(label)
    local footer = build_float_footer_from_config(config)
    local float_config = window_util.create_window_config(width, height, title, footer)
    local is_opened, window_id = pcall(vim.api.nvim_open_win, buffer_id, true, float_config)
    return (is_opened and window_id and vim.api.nvim_win_is_valid(window_id)) and window_id or nil
end

local function open_tab_window(buffer_id)
    local is_opened = pcall(function()
        require("ava-review.session.clone").with_internal_tabnew(function()
            vim.cmd("tabnew")
        end)
    end)
    if not is_opened then
        return nil
    end
    local window_id = vim.api.nvim_get_current_win()
    local placeholder = vim.api.nvim_win_get_buf(window_id)
    vim.api.nvim_win_set_buf(window_id, buffer_id)
    if placeholder ~= buffer_id and vim.api.nvim_buf_is_valid(placeholder) then
        pcall(vim.api.nvim_buf_delete, placeholder, { force = true })
    end
    return window_id
end

local function open_split_window(session, buffer_id, direction, config, size_options)
    local sizes = type(size_options) == "table" and size_options or {}
    if not session.tab or not vim.api.nvim_tabpage_is_valid(session.tab) then
        return nil
    end
    if vim.api.nvim_get_current_tabpage() ~= session.tab then
        pcall(vim.api.nvim_set_current_tabpage, session.tab)
    end
    if direction == "horizontal" then
        local custom_height = type(sizes.height) == "number" and sizes.height > 0 and math.floor(sizes.height) or nil
        local height = custom_height and math.min(custom_height, math.max(5, vim.o.lines - 6))
            or M.get_horizontal_height()
        local is_opened = pcall(vim.cmd, ("botright %dsplit"):format(height))
        if not is_opened then
            return nil
        end
        local window_id = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(window_id, buffer_id)
        return window_id
    end
    local target_window_id = find_rightmost_window(session) or vim.api.nvim_tabpage_list_wins(session.tab)[1]
    if not target_window_id or not vim.api.nvim_win_is_valid(target_window_id) then
        return nil
    end
    local custom_width = type(sizes.width) == "number" and sizes.width > 0 and math.floor(sizes.width) or nil
    local width = custom_width and math.min(custom_width, math.max(20, vim.o.columns - 10))
        or M.get_vertical_width(config)
    local is_opened, window_id =
        pcall(vim.api.nvim_open_win, buffer_id, true, { split = "right", win = target_window_id, width = width })
    return (is_opened and window_id and vim.api.nvim_win_is_valid(window_id)) and window_id or nil
end

--- Opens and styles a window displaying `buffer_id` for `direction`
--- (`"vertical"`, `"horizontal"`, `"float"`, or `"tab"`), honoring optional
--- `size_options` (`{ width?, height? }`).
function M.open_for_direction(session, buffer_id, direction, kind, config, size_options)
    local window_id
    if direction == "float" then
        window_id = open_float_window(buffer_id, kind, config)
    elseif direction == "tab" then
        window_id = open_tab_window(buffer_id)
    else
        window_id = open_split_window(session, buffer_id, direction, config, size_options)
    end
    if window_id then
        style_agent_window(window_id, direction)
    end
    return window_id
end

return M
