-- Shared Neovim headless spec helpers for key simulation, fake-engine JSONL
-- inspection, buffer keymap checks, and observable floating-window lookup.
local M = {}

--- Feeds `lhs` through Neovim's keymap translation in synchronous test mode.
function M.press_key(lhs)
    local keys = vim.api.nvim_replace_termcodes(lhs, true, false, true)
    vim.api.nvim_feedkeys(keys, "xt", false)
end

--- Decodes JSON-RPC requests matching `method_name` from `log_path`.
function M.read_requests(log_path, method_name)
    if vim.fn.filereadable(log_path) == 0 then
        return {}
    end
    local matches = {}
    for _, line in ipairs(vim.fn.readfile(log_path)) do
        local is_ok, decoded = pcall(vim.json.decode, line)
        if is_ok and type(decoded) == "table" and decoded.method == method_name then
            matches[#matches + 1] = decoded
        end
    end
    return matches
end

--- Counts lines in `log_path` containing every substring passed in `...`.
function M.count_requests(log_path, ...)
    local needles, num_matches = { ... }, 0
    if vim.fn.filereadable(log_path) == 0 then
        return 0
    end
    for _, line in ipairs(vim.fn.readfile(log_path)) do
        local has_all = true
        for _, needle in ipairs(needles) do
            has_all = has_all and line:find(needle, 1, true) ~= nil
        end
        num_matches = num_matches + (has_all and 1 or 0)
    end
    return num_matches
end

--- Returns the buffer-local keymap dictionary for `lhs` in `mode` on `buffer`,
--- or `nil` when absent (ignoring global mappings).
--- Use in Lua specs when asserting buffer-local bindings, including `<leader>`
--- and special-key sequences under any active `mapleader`.
function M.find_buffer_map(buffer, mode, lhs)
    if not buffer or not vim.api.nvim_buf_is_valid(buffer) then
        return nil
    end
    local mapping = vim.api.nvim_buf_call(buffer, function()
        return vim.fn.maparg(lhs, mode, false, true)
    end)
    if type(mapping) == "table" and mapping.buffer == 1 and mapping.lhs ~= nil then
        return mapping
    end
    return nil
end

--- Whether buffer `buffer` defines a buffer-local mapping for `lhs` in `mode`.
function M.has_buffer_map(buffer, mode, lhs)
    return M.find_buffer_map(buffer, mode, lhs) ~= nil
end

--- Flattens `window`'s floating window title into a plain string.
function M.window_title(window)
    local title = vim.api.nvim_win_get_config(window).title
    if type(title) == "string" then
        return title
    end
    if type(title) == "table" then
        local parts = {}
        for _, chunk in ipairs(title) do
            parts[#parts + 1] = chunk[1]
        end
        return table.concat(parts)
    end
    return ""
end

--- Finds an open floating window whose title contains `title_substring` (or any
--- floating window when `title_substring` is nil).
function M.find_floating_window(title_substring)
    for _, window in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(window) then
            local window_config = vim.api.nvim_win_get_config(window)
            if window_config.relative and window_config.relative ~= "" then
                if not title_substring or M.window_title(window):find(title_substring, 1, true) ~= nil then
                    return window
                end
            end
        end
    end
    return nil
end

--- Returns the current window after asserting it is a floating window.
function M.current_floating_window()
    local window = vim.api.nvim_get_current_win()
    local config = vim.api.nvim_win_get_config(window)
    assert(config.relative and config.relative ~= "", "expected current window to be a floating window")
    return window
end

--- Returns all buffer lines of the currently focused floating window.
function M.current_lines()
    return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(M.current_floating_window()), 0, -1, false)
end

--- Returns the newline-joined buffer text of the currently focused floating window.
function M.current_text()
    return table.concat(M.current_lines(), "\n")
end

--- Finds the open floating `ava-review-tui` results window (falling back to the current float).
function M.palette_results_window()
    for _, window in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_is_valid(window) then
            local config = vim.api.nvim_win_get_config(window)
            if config.relative and config.relative ~= "" then
                local buffer = vim.api.nvim_win_get_buf(window)
                if vim.bo[buffer].filetype == "ava-review-tui" then
                    return window
                end
            end
        end
    end
    return M.current_floating_window()
end

--- Returns all buffer lines of the active palette results floating window.
function M.palette_results_lines()
    return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(M.palette_results_window()), 0, -1, false)
end

--- Returns the newline-joined buffer text of the active palette results floating window.
function M.palette_results_text()
    return table.concat(M.palette_results_lines(), "\n")
end

--- Finds the 1-based line number of the first line containing `needle`.
function M.find_line_number(lines, needle)
    for line_index, line in ipairs(lines) do
        if line:find(needle, 1, true) then
            return line_index
        end
    end
    return nil
end

--- Joins the virtual text of every extmark in `buffer`, one mark per line.
function M.collect_virtual_text(buffer)
    local texts = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buffer, -1, 0, -1, { details = true })) do
        local parts = {}
        for _, chunk in ipairs((mark[4] and mark[4].virt_text) or {}) do
            parts[#parts + 1] = chunk[1]
        end
        if #parts > 0 then
            texts[#texts + 1] = table.concat(parts)
        end
    end
    return table.concat(texts, "\n")
end

--- Writes an executable shell script that logs its argv to `argv_log`,
--- emits a bracketed-paste ready escape sequence, and echoes stdin.
function M.create_fake_agent_script(argv_log)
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

--- Closes every active review tab registered in `session_module.by_tab`.
function M.close_all_review_tabs(session_module)
    local tabs = {}
    for tab in pairs(session_module.by_tab) do
        if vim.api.nvim_tabpage_is_valid(tab) then
            tabs[#tabs + 1] = tab
        end
    end
    for _, tab in ipairs(tabs) do
        if vim.api.nvim_tabpage_is_valid(tab) then
            vim.api.nvim_set_current_tabpage(tab)
            session_module.close_current()
        end
    end
end

--- Redraws and returns the rendered screen cells across `row_number` (1-based)
--- of `target_window`.
function M.read_screen_row(target_window, row_number)
    vim.cmd("redraw")
    local top_row, left_column = unpack(vim.fn.win_screenpos(target_window))
    local cells = {}
    for column = left_column, left_column + vim.api.nvim_win_get_width(target_window) - 1 do
        cells[#cells + 1] = vim.fn.screenstring(top_row + row_number - 1, column)
    end
    return table.concat(cells)
end

return M
