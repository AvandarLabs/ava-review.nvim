-- Defines :Jpr and <Plug>(jpr-*) mappings. Everything else loads on first use.
if vim.g.loaded_jpr then
    return
end
vim.g.loaded_jpr = true

vim.api.nvim_create_user_command("Jpr", function(command_options)
    require("jpr").command(command_options.fargs, command_options)
end, {
    nargs = "*",
    range = true,
    desc = "Review a GitHub pull request",
    complete = function(arglead, cmdline)
        return require("jpr").complete(arglead, cmdline)
    end,
})

vim.keymap.set("n", "<Plug>(jpr-palette)", function()
    require("jpr").command({})
end, { desc = "Open Jpr command palette" })
if vim.fn.maparg("<leader>a", "n") == "" then
    vim.keymap.set("n", "<leader>a", "<Plug>(jpr-palette)", { remap = true, silent = true, desc = "Open Jpr command palette" })
end
vim.keymap.set({ "n", "x" }, "<Plug>(jpr-comment)", function()
    require("jpr").action("comment")
end, { desc = "New GitHub draft comment on line or visual range" })
vim.keymap.set({ "n", "x" }, "<Plug>(jpr-suggest-comment)", function()
    require("jpr").action("suggest_comment")
end, { desc = "New GitHub draft comment pre-filled with a suggestion block" })
vim.keymap.set("n", "<Plug>(jpr-file-comment)", function()
    require("jpr").action("file_comment")
end, { desc = "New file-level GitHub draft comment" })
vim.keymap.set("n", "<Plug>(jpr-pr-comment)", function()
    require("jpr").action("pr_comment")
end, { desc = "New standalone pull request comment" })
vim.keymap.set("n", "<Plug>(jpr-comment-mode)", function()
    require("jpr").action("comment_mode")
end, { desc = "Toggle default comment mode between GitHub and local" })
vim.keymap.set("n", "<Plug>(jpr-full-diff)", function()
    require("jpr").action("full_diff")
end, { desc = "Switch to the full branch diff view" })
vim.keymap.set("n", "<Plug>(jpr-toggle-viewed)", function()
    require("jpr").action("toggle_viewed")
end, { desc = "Toggle viewed for the current file or directory" })
vim.keymap.set("n", "<Plug>(jpr-thread-popup)", function()
    require("jpr").action("thread_popup")
end, { desc = "Open the review thread popup on the cursor line" })
vim.keymap.set("n", "<Plug>(jpr-next-thread)", function()
    require("jpr").action("next_thread")
end, { desc = "Jump to the next review thread in the buffer" })
vim.keymap.set("n", "<Plug>(jpr-prev-thread)", function()
    require("jpr").action("prev_thread")
end, { desc = "Jump to the previous review thread in the buffer" })
vim.keymap.set("n", "<Plug>(jpr-send-agent)", function()
    require("jpr").action("send_agent")
end, { desc = "Send unsent local review threads to the coding agent (confirms)" })
vim.keymap.set("n", "<Plug>(jpr-submit-review)", function()
    require("jpr").action("submit_review")
end, { desc = "Open the GitHub review submission modal (confirms before submitting)" })
vim.keymap.set("n", "<Plug>(jpr-toggle-agent)", function()
    require("jpr").action("toggle_agent")
end, { desc = "Toggle the coding agent terminal panel without quitting it" })
vim.keymap.set("n", "<Plug>(jpr-toggle-panel)", function()
    require("jpr").action("toggle_panel")
end, { desc = "Toggle or reopen the diff sidebar panel in the current review tab" })
vim.keymap.set("n", "<Plug>(jpr-panel-open-tab)", function()
    require("jpr").action("panel_open_tab")
end, { desc = "Open selected sidebar item in a new review tab" })
vim.keymap.set("n", "<Plug>(jpr-panel-open-vsplit)", function()
    require("jpr").action("panel_open_vsplit")
end, { desc = "Open selected sidebar item in a vertical split" })
vim.keymap.set("n", "<Plug>(jpr-panel-open-split)", function()
    require("jpr").action("panel_open_split")
end, { desc = "Open selected sidebar item in a horizontal split" })
vim.keymap.set("n", "<Plug>(jpr-reset-layout)", function()
    require("jpr").action("reset_layout")
end, { desc = "Reset Jpr review tab window layout" })
local loaded_jpr = package.loaded["jpr"]
local should_bind_default_reset_layout = loaded_jpr == nil
    or (
        type(loaded_jpr.config) == "table"
        and type(loaded_jpr.config.keys) == "table"
        and loaded_jpr.config.keys.reset_layout == "<C-w>="
    )
if should_bind_default_reset_layout and vim.fn.maparg("<C-w>=", "n") == "" then
    vim.keymap.set("n", "<C-w>=", function()
        local session_module = package.loaded["jpr.session"]
        if session_module and session_module.current() ~= nil then
            return "<Cmd>lua require('jpr').action('reset_layout')<CR>"
        end
        return "<C-w>="
    end, { expr = true, remap = false, silent = true, desc = "Reset Jpr review layout or equalize windows" })
end
