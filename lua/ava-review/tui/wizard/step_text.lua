-- Single-line editable text-input wizard step painting, Insert-mode continuity, and keybindings.
local render = require("ava-review.tui.render")
local window = require("ava-review.tui.wizard.window")

local M = {}

local function read_text_step_value(buffer_id)
    if not buffer_id or not vim.api.nvim_buf_is_valid(buffer_id) then
        return ""
    end
    return vim.api.nvim_buf_get_lines(buffer_id, 0, 1, false)[1] or ""
end

local function bind_text_step_keys(controller, state, step)
    local submit = function()
        local value = read_text_step_value(state.buf)
        controller.commit_step_answer(state, step, value, function(error_message)
            local width = window.get_modal_width()
            local virt_lines = render.create_virt_lines_from_text_step(step, error_message, width)
            window.paint_text_virt_lines(state.buf, state.win, virt_lines, width)
            controller.ensure_insert_mode(state, state.win, "win")
        end)
    end
    local go_back = function()
        local draft_value = read_text_step_value(state.buf)
        controller.step_back_from_step(state, step, draft_value, true)
    end
    local keymap_options = { buffer = state.buf, nowait = true, silent = true }
    for _, lhs in ipairs({ "<CR>", "<Tab>" }) do
        vim.keymap.set({ "i", "n" }, lhs, submit, keymap_options)
    end
    vim.keymap.set({ "i", "n" }, "<S-Tab>", go_back, keymap_options)
    for _, lhs in ipairs({ "q", "<Esc>" }) do
        vim.keymap.set("n", lhs, controller.close, keymap_options)
    end
end

--- Opens a `text` input step inside the active wizard `state`.
--- @param controller table
--- @param state table
--- @param step table
function M.open(controller, state, step)
    local width = window.get_modal_width()
    local preferred = controller.get_preferred_step_value(step, state.answers, state.context)
    local initial_text = preferred ~= nil and tostring(preferred) or ""
    local title = (" Step %d of %d · %s "):format(state.step_index, #state.active_steps, tostring(step.label))
    local footer = " "
        .. render.build_text_step_footer(state.step_index, #state.active_steps, state.can_return_to_palette)
        .. " "
    local virt_lines = render.create_virt_lines_from_text_step(step, nil, width)

    state.buf, state.win = window.create_text_window(title, footer, initial_text, virt_lines, width)
    controller.register_cleanup_guards(state, state.buf, state.win)
    bind_text_step_keys(controller, state, step)
    controller.ensure_insert_mode(state, state.win, "win")
end

return M
