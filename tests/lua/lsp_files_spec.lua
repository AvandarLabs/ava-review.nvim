-- Entry point for native LSP file operation specs (split into lsp_files_spec/*.lua).
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local ava_review = require("ava-review")
local lsp_files = require("ava-review.lsp_files")

local original_get_clients = vim.lsp.get_clients
local original_ui_select = vim.ui.select
local original_notify = vim.notify

local context = {
    ava_review = ava_review,
    lsp_files = lsp_files,
    create_temp_worktree = function()
        local directory = vim.fn.tempname()
        vim.fn.mkdir(directory, "p")
        return vim.uv.fs_realpath(directory) or directory
    end,
    write_lines = function(path, lines)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        vim.fn.writefile(lines, path)
    end,
    open_buffer = function(path)
        local buffer = vim.fn.bufadd(path)
        vim.fn.bufload(buffer)
        vim.bo[buffer].modified = false
        return buffer
    end,
    list_directory_entries = function(directory)
        local entries = {}
        local handle = vim.uv.fs_scandir(directory)
        if not handle then
            return entries
        end
        while true do
            local name = vim.uv.fs_scandir_next(handle)
            if not name then
                break
            end
            entries[name] = true
        end
        return entries
    end,
    restore_stubs = function()
        vim.lsp.get_clients = original_get_clients
        vim.ui.select = original_ui_select
        vim.notify = original_notify
        require("ava-review.notify").set_listener(nil)
        ava_review.setup({})
    end,
}

dofile(root .. "/tests/lua/lsp_files_spec/rename_ops.lua")(context)
dofile(root .. "/tests/lua/lsp_files_spec/create_and_edge_cases.lua")(context)

print("lsp_files_spec: ok")
