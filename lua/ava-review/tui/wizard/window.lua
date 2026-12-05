-- Floating window creation, geometry clamping, lifecycle, and buffer/extmark
-- painting helpers shared by the command palette, wizard, and floating modals.
local render = require("ava-review.tui.render")

local M = {}

local namespace = vim.api.nvim_create_namespace("ava-review-tui")
local prompt_namespace = vim.api.nvim_create_namespace("ava-review-tui-prompt")
local PROMPT_OUTER_HEIGHT = 3
local PALETTE_PLACEHOLDER = "Type to filter commands..."

local function get_centered_row(height)
    local centered = math.floor((vim.o.lines - height) / 2) - 1
    local max_row = math.max(0, vim.o.lines - height - 2)
    return math.max(0, math.min(centered, max_row))
end

local function get_centered_col(width)
    return math.max(0, math.floor((vim.o.columns - width) / 2))
end

local function open_floating_window_or_cleanup(buffer_id, config, should_enter)
    local should_focus_window = should_enter ~= false
    local is_ok, window_or_error = pcall(vim.api.nvim_open_win, buffer_id, should_focus_window, config)
    if not is_ok then
        if vim.api.nvim_buf_is_valid(buffer_id) then
            pcall(vim.api.nvim_buf_delete, buffer_id, { force = true })
        end
        error(window_or_error)
    end
    return window_or_error
end

--- Returns the clamped floating modal inner width for the current editor size.
--- @return integer
function M.get_modal_width()
    local preferred_width = math.max(56, math.min(92, vim.o.columns - 6))
    local max_allowed_width = math.max(20, vim.o.columns - 4)
    return math.min(preferred_width, max_allowed_width)
end

--- Returns the clamped floating modal inner height for `line_count` and `min_height`.
--- @param line_count integer
--- @param min_height integer
--- @return integer
function M.get_modal_height_from_lines(line_count, min_height)
    local max_viewport_height = math.max(1, vim.o.lines - 4)
    local floor_height = math.min(math.max(1, tonumber(min_height) or 6), max_viewport_height)
    return math.min(math.max(floor_height, tonumber(line_count) or floor_height), max_viewport_height)
end

--- Returns clamped `(width, height)` dimensions for a centered floating
--- terminal window (~80%x75% of the viewport), honoring `min_preferred_width`.
--- @param min_preferred_width integer|nil
--- @return integer width, integer height
function M.get_terminal_float_dimensions(min_preferred_width)
    local max_width = math.max(24, vim.o.columns - 4)
    local max_height = math.max(10, vim.o.lines - 4)
    local preferred_width = tonumber(min_preferred_width) or 64
    local width = math.min(max_width, math.max(math.min(preferred_width, max_width), math.floor(vim.o.columns * 0.8)))
    local height = math.min(max_height, math.max(math.min(18, max_height), math.floor(vim.o.lines * 0.75)))
    return width, height
end

--- Creates centered rounded floating window options for `nvim_open_win`.
--- @param width integer
--- @param height integer
--- @param title string
--- @param footer string|nil
--- @return table
function M.create_window_config(width, height, title, footer)
    local config = {
        relative = "editor",
        row = get_centered_row(height),
        col = get_centered_col(width),
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
        title = render.to_single_line(title),
        title_pos = "center",
    }
    if type(footer) == "string" and footer ~= "" then
        config.footer = render.to_single_line(footer)
        config.footer_pos = "center"
    end
    return config
end

--- Safely closes a floating window handle and force-deletes its scratch buffer.
--- @param window_id integer|nil
--- @param buffer_id integer|nil
function M.close_handle(window_id, buffer_id)
    if window_id and vim.api.nvim_win_is_valid(window_id) then
        pcall(vim.api.nvim_win_close, window_id, true)
    end
    if buffer_id and vim.api.nvim_buf_is_valid(buffer_id) then
        pcall(vim.api.nvim_buf_delete, buffer_id, { force = true })
    end
end

--- Replaces `buffer_id`'s lines with `layout.lines` and applies its byte-range
--- highlights inside `target_namespace` (defaulting to the wizard namespace).
--- @param buffer_id integer
--- @param layout table
--- @param target_namespace integer|nil
function M.apply_layout_to_buffer(buffer_id, layout, target_namespace)
    local active_namespace = target_namespace or namespace
    vim.bo[buffer_id].modifiable = true
    vim.api.nvim_buf_set_lines(buffer_id, 0, -1, false, layout.lines)
    vim.bo[buffer_id].modifiable = false
    vim.api.nvim_buf_clear_namespace(buffer_id, active_namespace, 0, -1)
    for _, highlight in ipairs(layout.highlights or {}) do
        vim.api.nvim_buf_set_extmark(buffer_id, active_namespace, highlight.line, highlight.col_start, {
            end_col = highlight.col_end,
            hl_group = highlight.group,
            strict = false,
        })
    end
end

local function resize_centered_window(window_id, width, height)
    if not window_id or not vim.api.nvim_win_is_valid(window_id) then
        return
    end
    pcall(vim.api.nvim_win_set_config, window_id, {
        relative = "editor",
        row = get_centered_row(height),
        col = get_centered_col(width),
        width = width,
        height = height,
    })
end

--- Creates a Normal-mode scratch buffer and centered floating window for a menu layout.
--- @param title string
--- @param layout table
--- @param width integer
--- @return integer buffer_id, integer window_id
function M.create_menu_window(title, layout, width)
    local buffer_id = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer_id].buftype = "nofile"
    vim.bo[buffer_id].bufhidden = "wipe"
    vim.bo[buffer_id].filetype = "ava-review-tui"
    M.apply_layout_to_buffer(buffer_id, layout)

    local height = M.get_modal_height_from_lines(#layout.lines, 6)
    local window_id = open_floating_window_or_cleanup(buffer_id, M.create_window_config(width, height, title, nil))
    vim.api.nvim_set_option_value("cursorline", true, { win = window_id, scope = "local" })
    vim.api.nvim_set_option_value("wrap", false, { win = window_id, scope = "local" })
    local cursor_line = math.max(1, math.min(layout.cursor_line or 1, math.max(1, #layout.lines)))
    pcall(vim.api.nvim_win_set_cursor, window_id, { cursor_line, 0 })
    return buffer_id, window_id
end

--- Repaints a menu floating window with `layout`, updating height and cursor row.
--- @param buffer_id integer
--- @param window_id integer
--- @param layout table
--- @param width integer
function M.paint_menu_window(buffer_id, window_id, layout, width)
    if not buffer_id or not vim.api.nvim_buf_is_valid(buffer_id) then
        return
    end
    M.apply_layout_to_buffer(buffer_id, layout)
    local height = M.get_modal_height_from_lines(#layout.lines, 6)
    resize_centered_window(window_id, width, height)
    if window_id and vim.api.nvim_win_is_valid(window_id) then
        local cursor_line = math.max(1, math.min(layout.cursor_line or 1, math.max(1, #layout.lines)))
        pcall(vim.api.nvim_win_set_cursor, window_id, { cursor_line, 0 })
    end
end

--- Paints wrapped helper and validation virtual lines above the text-step input
--- and resizes the centered floating window to fit.
--- @param buffer_id integer
--- @param window_id integer
--- @param virt_lines table[]
--- @param width integer
function M.paint_text_virt_lines(buffer_id, window_id, virt_lines, width)
    if not buffer_id or not vim.api.nvim_buf_is_valid(buffer_id) then
        return
    end
    vim.api.nvim_buf_clear_namespace(buffer_id, namespace, 0, -1)
    vim.api.nvim_buf_set_extmark(buffer_id, namespace, 0, 0, {
        virt_lines = virt_lines,
        virt_lines_above = true,
    })
    local height = M.get_modal_height_from_lines(#virt_lines + 1, 4)
    resize_centered_window(window_id, width, height)
end

--- Creates a single-line editable floating window for a wizard `text` step.
--- @param title string
--- @param footer string
--- @param initial_text string
--- @param virt_lines table[]
--- @param width integer
--- @return integer buffer_id, integer window_id
function M.create_text_window(title, footer, initial_text, virt_lines, width)
    local buffer_id = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer_id].buftype = "nofile"
    vim.bo[buffer_id].bufhidden = "wipe"
    vim.bo[buffer_id].filetype = "ava-review-tui-input"
    vim.bo[buffer_id].modifiable = true

    local single_line_text = render.to_single_line(initial_text)
    vim.api.nvim_buf_set_lines(buffer_id, 0, -1, false, { single_line_text })

    local height = M.get_modal_height_from_lines(#virt_lines + 1, 4)
    local window_id = open_floating_window_or_cleanup(buffer_id, M.create_window_config(width, height, title, footer))
    vim.api.nvim_set_option_value("cursorline", false, { win = window_id, scope = "local" })
    vim.api.nvim_set_option_value("wrap", false, { win = window_id, scope = "local" })
    M.paint_text_virt_lines(buffer_id, window_id, virt_lines, width)
    local is_insert_mode = vim.fn.mode(1):sub(1, 1) == "i"
    local cursor_col = is_insert_mode and #single_line_text or math.max(0, #single_line_text - 1)
    pcall(vim.api.nvim_win_set_cursor, window_id, { 1, cursor_col })
    return buffer_id, window_id
end

local function create_palette_stack_geometry(results_line_count, width)
    local max_results_height = math.max(1, vim.o.lines - PROMPT_OUTER_HEIGHT - 4)
    local floor_height = math.min(6, max_results_height)
    local results_height = math.min(math.max(floor_height, tonumber(results_line_count) or floor_height), max_results_height)
    local total_outer_height = PROMPT_OUTER_HEIGHT + results_height + 2
    local centered_row = math.floor((vim.o.lines - total_outer_height) / 2)
    local max_row = math.max(0, vim.o.lines - total_outer_height - 1)
    local prompt_row = math.max(0, math.min(centered_row, max_row))
    return {
        prompt_row = prompt_row,
        results_row = prompt_row + PROMPT_OUTER_HEIGHT,
        col = get_centered_col(width),
        width = width,
        results_height = results_height,
    }
end

--- Applies inline `> ` prompt prefix and optional empty placeholder to `prompt_buffer`.
--- @param prompt_buffer integer
--- @param is_empty boolean
function M.paint_palette_prompt_decorations(prompt_buffer, is_empty)
    if not prompt_buffer or not vim.api.nvim_buf_is_valid(prompt_buffer) then
        return
    end
    vim.api.nvim_buf_clear_namespace(prompt_buffer, prompt_namespace, 0, -1)
    vim.api.nvim_buf_set_extmark(prompt_buffer, prompt_namespace, 0, 0, {
        virt_text = { { "> ", "AvaReviewTitle" } },
        virt_text_pos = "inline",
        right_gravity = false,
    })
    if is_empty then
        vim.api.nvim_buf_set_extmark(prompt_buffer, prompt_namespace, 0, 0, {
            virt_text = { { PALETTE_PLACEHOLDER, "AvaReviewMuted" } },
            virt_text_pos = "eol",
        })
    end
end

local function create_stacked_window_config(row, col, width, height, title)
    local config = {
        relative = "editor",
        row = row,
        col = col,
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
    }
    if type(title) == "string" and title ~= "" then
        config.title = render.to_single_line(title)
        config.title_pos = "center"
    end
    return config
end

--- Creates stacked floating windows for the filterable command palette:
--- a 1-line editable prompt on top and a read-only scrollable results window below.
--- @param title string
--- @param layout table
--- @param width integer
--- @return integer prompt_buffer, integer prompt_window, integer results_buffer, integer results_window
function M.create_palette_windows(title, layout, width)
    local geometry = create_palette_stack_geometry(#layout.lines, width)

    local results_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[results_buffer].buftype = "nofile"
    vim.bo[results_buffer].bufhidden = "wipe"
    vim.bo[results_buffer].filetype = "ava-review-tui"
    M.apply_layout_to_buffer(results_buffer, layout)

    local results_config = create_stacked_window_config(geometry.results_row, geometry.col, width, geometry.results_height, nil)
    local results_window = open_floating_window_or_cleanup(results_buffer, results_config, false)
    vim.api.nvim_set_option_value("cursorline", true, { win = results_window, scope = "local" })
    vim.api.nvim_set_option_value("wrap", false, { win = results_window, scope = "local" })
    local cursor_line = math.max(1, math.min(layout.cursor_line or 1, math.max(1, #layout.lines)))
    pcall(vim.api.nvim_win_set_cursor, results_window, { cursor_line, 0 })

    local prompt_buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[prompt_buffer].buftype = "nofile"
    vim.bo[prompt_buffer].bufhidden = "wipe"
    vim.bo[prompt_buffer].filetype = "ava-review-tui-input"
    vim.bo[prompt_buffer].modifiable = true
    vim.api.nvim_buf_set_lines(prompt_buffer, 0, -1, false, { "" })

    local prompt_config = create_stacked_window_config(geometry.prompt_row, geometry.col, width, 1, title)
    local is_ok, prompt_window_or_error = pcall(open_floating_window_or_cleanup, prompt_buffer, prompt_config, true)
    if not is_ok then
        M.close_handle(results_window, results_buffer)
        error(prompt_window_or_error)
    end
    vim.api.nvim_set_option_value("cursorline", false, { win = prompt_window_or_error, scope = "local" })
    vim.api.nvim_set_option_value("wrap", false, { win = prompt_window_or_error, scope = "local" })
    M.paint_palette_prompt_decorations(prompt_buffer, true)
    return prompt_buffer, prompt_window_or_error, results_buffer, results_window
end

--- Repaints the palette results buffer and repositions both stacked floating windows.
--- @param results_buffer integer
--- @param results_window integer
--- @param prompt_window integer
--- @param layout table
--- @param width integer
function M.paint_palette_results(results_buffer, results_window, prompt_window, layout, width)
    if not results_buffer or not vim.api.nvim_buf_is_valid(results_buffer) then
        return
    end
    M.apply_layout_to_buffer(results_buffer, layout)
    local geometry = create_palette_stack_geometry(#layout.lines, width)
    if prompt_window and vim.api.nvim_win_is_valid(prompt_window) then
        pcall(vim.api.nvim_win_set_config, prompt_window, {
            relative = "editor",
            row = geometry.prompt_row,
            col = geometry.col,
            width = width,
            height = 1,
        })
    end
    if results_window and vim.api.nvim_win_is_valid(results_window) then
        pcall(vim.api.nvim_win_set_config, results_window, {
            relative = "editor",
            row = geometry.results_row,
            col = geometry.col,
            width = width,
            height = geometry.results_height,
        })
        local cursor_line = math.max(1, math.min(layout.cursor_line or 1, math.max(1, #layout.lines)))
        pcall(vim.api.nvim_win_set_cursor, results_window, { cursor_line, 0 })
    end
end

return M
