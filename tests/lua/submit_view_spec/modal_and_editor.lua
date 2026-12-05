local session = require("ava-review.session")
local main_window = require("ava-review.views.main_window")
local submit_view = require("ava-review.views.submit")

local function test_no_session_and_modal_open_with_radio_selection(context)
    local helpers = context.helpers
    session.submit_current()
    assert(#context.errors == 1 and context.errors[1]:find("no pull request", 1, true) ~= nil, vim.inspect(context.errors))
    while #context.errors > 0 do table.remove(context.errors) end

    session.start({ worktree = context.worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function() return review.view.pr ~= nil end), "session syncs")

    local previews_before = #helpers.read_requests(context.log, "submitPreview")
    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "submit modal opens")
    assert(#helpers.read_requests(context.log, "submitPreview") == previews_before + 1, "submitPreview RPC sent")

    local modal_window = context.find_submit_window()
    local modal_buffer = vim.api.nvim_win_get_buf(modal_window)
    local modal_config = vim.api.nvim_win_get_config(modal_window)
    assert(modal_config.relative == "editor", "submit modal is floating")
    assert(
        vim.deep_equal(modal_config.border, { "╭", "─", "╮", "│", "╯", "─", "╰", "│" }),
        "submit modal has rounded border: " .. vim.inspect(modal_config.border)
    )
    assert(vim.bo[modal_buffer].buftype == "nofile", "submit modal buftype is nofile")
    assert(vim.bo[modal_buffer].filetype == "markdown", "submit modal filetype is markdown")
    assert(vim.bo[modal_buffer].modifiable == false, "submit modal is read-only")

    helpers.press_key("2")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  [x] 2. Approve") ~= nil, "2 selects APPROVE")
    helpers.press_key("3")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  [x] 3. Request changes") ~= nil, "3 selects REQUEST_CHANGES")
    helpers.press_key("1")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  [x] 1. Comment") ~= nil, "1 selects COMMENT")
    return review, modal_window
end

local function test_summary_editor_save_cancel_and_clear(context, modal_window)
    local helpers = context.helpers
    helpers.press_key("e")
    local editor_window = context.find_summary_editor_window()
    assert(editor_window ~= nil and vim.api.nvim_win_is_valid(editor_window), "summary editor opened")
    local editor_buffer = vim.api.nvim_win_get_buf(editor_window)
    assert(vim.bo[editor_buffer].buftype == "nofile", "editor buftype is nofile")
    assert(vim.bo[editor_buffer].filetype == "markdown", "editor filetype is markdown")
    vim.api.nvim_buf_set_lines(editor_buffer, 0, -1, false, { "Looks solid", "Nice tests" })
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(editor_window), "<C-s> closes summary editor")
    assert(vim.api.nvim_get_current_win() == modal_window, "focus returned to submit modal")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  Looks solid") ~= nil, "summary line 1 rendered")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  Nice tests") ~= nil, "summary line 2 rendered")

    helpers.press_key("e")
    local cancel_q_window = context.find_summary_editor_window()
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(cancel_q_window), 0, -1, false, { "Discarded text" })
    helpers.press_key("q")
    assert(not vim.api.nvim_win_is_valid(cancel_q_window) and vim.api.nvim_get_current_win() == modal_window, "q closes editor")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  Looks solid") ~= nil, "q preserves prior summary")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "Discarded text") == nil, "q discards unsaved text")

    helpers.press_key("e")
    local cancel_esc_window = context.find_summary_editor_window()
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(cancel_esc_window), 0, -1, false, { "Also discarded" })
    helpers.press_key("<Esc>")
    assert(not vim.api.nvim_win_is_valid(cancel_esc_window), "<Esc> closes editor")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  Looks solid") ~= nil, "<Esc> preserves summary")

    helpers.press_key("e")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(context.find_summary_editor_window()), 0, -1, false, { "" })
    helpers.press_key("<C-s>")
    assert(helpers.find_line_number(context.get_window_lines(modal_window), "  (optional for Approve / Drafts; required for empty Comment)") ~= nil)
end

local function test_draft_jump_and_close_cleanup(context, review, modal_window)
    local helpers = context.helpers
    local draft_row = helpers.find_line_number(context.get_window_lines(modal_window), "README.md:2:")
    assert(draft_row ~= nil, "draft row rendered in modal")
    local submits_before_jump = #helpers.read_requests(context.log, "submitReview")
    vim.api.nvim_win_set_cursor(modal_window, { draft_row, 0 })
    helpers.press_key("<CR>")
    assert(not vim.api.nvim_win_is_valid(modal_window), "<CR> on draft row closes submit modal")
    assert(#helpers.read_requests(context.log, "submitReview") == submits_before_jump, "<CR> does not call submitReview")
    local main_window_id = main_window.find(review)
    assert(vim.api.nvim_get_current_win() == main_window_id, "focus moved to main_window")
    assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main_window_id)):sub(-9) == "README.md", "opened draft file")
    assert(vim.api.nvim_win_get_cursor(main_window_id)[1] == 2, "cursor placed at anchor line 2")

    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "reopened submit modal")
    local q_modal_window = context.find_submit_window()
    helpers.press_key("q")
    assert(not vim.api.nvim_win_is_valid(q_modal_window), "q closes submit modal")

    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "reopened submit modal for Esc")
    local esc_modal_window = context.find_submit_window()
    helpers.press_key("<Esc>")
    assert(not vim.api.nvim_win_is_valid(esc_modal_window), "<Esc> closes submit modal")

    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "reopened modal with sub-editor")
    local parent_modal_window = context.find_submit_window()
    local parent_modal_buffer = vim.api.nvim_win_get_buf(parent_modal_window)
    helpers.press_key("e")
    local sub_editor_buffer = vim.api.nvim_win_get_buf(context.find_summary_editor_window())
    submit_view.close(review)
    assert(not vim.api.nvim_win_is_valid(parent_modal_window), "M.close closes modal window")
    assert(not vim.api.nvim_buf_is_valid(parent_modal_buffer), "M.close wipes modal buffer")
    assert(not vim.api.nvim_buf_is_valid(sub_editor_buffer), "M.close wipes open summary sub-editor")

    session.submit_current()
    assert(vim.wait(3000, function() return context.find_submit_window() ~= nil end), "reopened modal for BufWipeout")
    local wipe_modal_window = context.find_submit_window()
    helpers.press_key("e")
    local wipe_sub_editor_buffer = vim.api.nvim_win_get_buf(context.find_summary_editor_window())
    vim.api.nvim_win_close(wipe_modal_window, true)
    assert(not vim.api.nvim_buf_is_valid(wipe_sub_editor_buffer), "BufWipeout on modal closes sub-editor")
end

return function(context)
    local review, modal_window = test_no_session_and_modal_open_with_radio_selection(context)
    test_summary_editor_save_cancel_and_clear(context, modal_window)
    test_draft_jump_and_close_cleanup(context, review, modal_window)
    context.review = review
end
