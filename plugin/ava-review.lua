-- Defines :AvaReview (:AvaRev) and <Plug>(ava-review-*) mappings. Everything else loads on first use.
if vim.g.loaded_ava_review then
    return
end
vim.g.loaded_ava_review = true

local function invoke_ava_review_command(command_options)
    require("ava-review").command(command_options.fargs, command_options)
end

local user_command_options = {
    nargs = "*",
    range = true,
    desc = "Review a GitHub pull request with Ava Review",
    complete = function(arglead, cmdline)
        return require("ava-review").complete(arglead, cmdline)
    end,
}

vim.api.nvim_create_user_command("AvaReview", invoke_ava_review_command, user_command_options)
vim.api.nvim_create_user_command("AvaRev", invoke_ava_review_command, user_command_options)

vim.keymap.set("n", "<Plug>(ava-review-palette)", function()
    require("ava-review").command({})
end, { desc = "Open Ava Review command palette" })
if vim.fn.maparg("<leader>a", "n") == "" then
    vim.keymap.set(
        "n",
        "<leader>a",
        "<Plug>(ava-review-palette)",
        { remap = true, silent = true, desc = "Open Ava Review command palette" }
    )
end
vim.keymap.set({ "n", "x" }, "<Plug>(ava-review-comment)", function()
    require("ava-review").action("comment")
end, { desc = "New GitHub draft comment on line or visual range" })
vim.keymap.set({ "n", "x" }, "<Plug>(ava-review-suggest-comment)", function()
    require("ava-review").action("suggest_comment")
end, { desc = "New GitHub draft comment pre-filled with a suggestion block" })
vim.keymap.set("n", "<Plug>(ava-review-file-comment)", function()
    require("ava-review").action("file_comment")
end, { desc = "New file-level GitHub draft comment" })
vim.keymap.set("n", "<Plug>(ava-review-pr-comment)", function()
    require("ava-review").action("pr_comment")
end, { desc = "New standalone pull request comment" })
vim.keymap.set("n", "<Plug>(ava-review-comment-mode)", function()
    require("ava-review").action("comment_mode")
end, { desc = "Toggle default comment mode between GitHub and local" })
vim.keymap.set("n", "<Plug>(ava-review-full-diff)", function()
    require("ava-review").action("full_diff")
end, { desc = "Switch to the full branch diff view" })
vim.keymap.set("n", "<Plug>(ava-review-toggle-viewed)", function()
    require("ava-review").action("toggle_viewed")
end, { desc = "Toggle viewed for the current file or directory" })
vim.keymap.set("n", "<Plug>(ava-review-thread-popup)", function()
    require("ava-review").action("thread_popup")
end, { desc = "Open the review thread popup on the cursor line" })
vim.keymap.set("n", "<Plug>(ava-review-next-thread)", function()
    require("ava-review").action("next_thread")
end, { desc = "Jump to the next review thread in the buffer" })
vim.keymap.set("n", "<Plug>(ava-review-prev-thread)", function()
    require("ava-review").action("prev_thread")
end, { desc = "Jump to the previous review thread in the buffer" })
vim.keymap.set("n", "<Plug>(ava-review-send-agent)", function()
    require("ava-review").action("send_agent")
end, { desc = "Send unsent local review threads to the coding agent (confirms)" })
vim.keymap.set("n", "<Plug>(ava-review-submit-review)", function()
    require("ava-review").action("submit_review")
end, { desc = "Open the GitHub review submission modal (confirms before submitting)" })
vim.keymap.set({ "n", "x" }, "<Plug>(ava-review-toggle-agent)", function()
    require("ava-review").action("toggle_agent")
end, { desc = "Toggle the coding agent panel or insert visual code reference" })
vim.keymap.set("n", "<Plug>(ava-review-toggle-panel)", function()
    require("ava-review").action("toggle_panel")
end, { desc = "Toggle or reopen the diff sidebar panel in the current review tab" })
vim.keymap.set("n", "<Plug>(ava-review-panel-open-tab)", function()
    require("ava-review").action("panel_open_tab")
end, { desc = "Open selected sidebar item in a new review tab" })
vim.keymap.set("n", "<Plug>(ava-review-panel-open-vsplit)", function()
    require("ava-review").action("panel_open_vsplit")
end, { desc = "Open selected sidebar item in a vertical split" })
vim.keymap.set("n", "<Plug>(ava-review-panel-open-split)", function()
    require("ava-review").action("panel_open_split")
end, { desc = "Open selected sidebar item in a horizontal split" })
vim.keymap.set("n", "<Plug>(ava-review-reset-layout)", function()
    require("ava-review").action("reset_layout")
end, { desc = "Reset Ava Review tab window layout" })
local function has_global_keymap(mode, lhs)
    local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
    for _, entry in ipairs(vim.api.nvim_get_keymap(mode)) do
        if entry.lhsraw == target then
            return true
        end
    end
    return false
end
local loaded_ava_review = package.loaded["ava-review"]
local should_bind_default_toggle_agent = loaded_ava_review == nil
    or (
        type(loaded_ava_review.config) == "table"
        and type(loaded_ava_review.config.keys) == "table"
        and loaded_ava_review.config.keys.toggle_agent == "<leader>A"
    )
if should_bind_default_toggle_agent then
    for _, mode in ipairs({ "n", "x" }) do
        if not has_global_keymap(mode, "<leader>A") then
            vim.keymap.set(
                mode,
                "<leader>A",
                "<Plug>(ava-review-toggle-agent)",
                { remap = true, silent = true, desc = "Toggle coding agent panel or insert visual code reference" }
            )
        end
    end
end
local should_bind_default_reset_layout = loaded_ava_review == nil
    or (
        type(loaded_ava_review.config) == "table"
        and type(loaded_ava_review.config.keys) == "table"
        and loaded_ava_review.config.keys.reset_layout == "<C-w>="
    )
if should_bind_default_reset_layout and vim.fn.maparg("<C-w>=", "n") == "" then
    vim.keymap.set("n", "<C-w>=", function()
        local session_module = package.loaded["ava-review.session"]
        if session_module and session_module.current() ~= nil then
            return "<Cmd>lua require('ava-review').action('reset_layout')<CR>"
        end
        return "<C-w>="
    end, { expr = true, remap = false, silent = true, desc = "Reset Ava Review layout or equalize windows" })
end
