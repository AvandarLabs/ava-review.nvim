-- Read-only thread history floating pane docked directly above the reply
-- compose window (`ava-review.comments.compose`).
local popup = require("ava-review.comments.popup")
local render = require("ava-review.render.threads")

local M = {}

local namespace = vim.api.nvim_create_namespace("ava-review-reply-history")

--- Computes centered stacked geometry `{ width, col, history_row,
--- history_height, reply_row, reply_height }` for a docked two-pane reply modal
--- (read-only thread history pane above the editable reply pane).
function M.create_stacked_geometry(total_lines, total_columns, history_line_count)
    local width = math.min(86, math.max(54, total_columns - 12))
    local column = math.max(2, math.floor((total_columns - width) / 2))
    local usable_rows = math.max(8, total_lines - 6)
    local reply_height = math.min(10, math.max(4, math.floor(usable_rows * 0.4)))
    local max_history_height = math.max(4, usable_rows - reply_height)
    local history_height = math.min(max_history_height, math.max(4, history_line_count))
    local total_height = history_height + reply_height + 4
    local history_row = math.max(1, math.floor((total_lines - total_height) / 2))
    local reply_row = history_row + history_height + 2
    return {
        width = width,
        col = column,
        history_row = history_row,
        history_height = history_height,
        reply_row = reply_row,
        reply_height = reply_height,
    }
end

local function bind_history_keys(buffer, callbacks)
    local map = function(lhs, handler, description)
        vim.keymap.set("n", lhs, handler, { buffer = buffer, nowait = true, silent = true, desc = description })
    end
    map("<Tab>", callbacks.on_focus_reply, "Focus reply input")
    map("<C-w>j", callbacks.on_focus_reply, "Focus reply input")
    map("q", callbacks.on_cancel, "Cancel reply")
    map("<Esc>", callbacks.on_cancel, "Cancel reply")
    map("<C-s>", callbacks.on_submit, "Submit reply")
end

--- Opens the read-only thread history floating pane for `thread` at `geometry`,
--- pre-scrolled to the start of the last message, and returns `{ buf, win }`.
--- Reuses `precomputed_layout` when provided to avoid rendering the layout twice.
function M.open(thread, geometry, callbacks, precomputed_layout)
    local layout = precomputed_layout
        or render.create_popup_layout_from_threads({ thread }, { include_footer = false })
    local buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer].buftype = "nofile"
    vim.bo[buffer].bufhidden = "wipe"
    vim.bo[buffer].filetype = "markdown"
    popup.paint_layout(buffer, layout, namespace)
    local window = vim.api.nvim_open_win(buffer, false, {
        relative = "editor",
        row = geometry.history_row,
        col = geometry.col,
        width = geometry.width,
        height = geometry.history_height,
        style = "minimal",
        border = "rounded",
        title = " Thread History ",
        title_pos = "center",
        footer = " <Tab>/<C-w>j reply · q cancel ",
        footer_pos = "center",
    })
    vim.api.nvim_set_option_value("wrap", true, { win = window, scope = "local" })
    popup.scroll_to_last_message(window, layout)
    bind_history_keys(buffer, callbacks)
    return { buf = buffer, win = window }
end

return M
