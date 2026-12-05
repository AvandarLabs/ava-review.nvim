-- Buffer snapshot, WorkspaceEdit application, autosave, and open-buffer path
-- updates for `ava-review.lsp_files`.
local clients = require("ava-review.lsp_files.clients")

local M = {}

--- Returns an opaque buffer-state snapshot before applying LSP `WorkspaceEdit`s,
--- passed to `autosave_edited_buffers` to identify which clean buffers were edited.
function M.create_dirty_snapshot()
    local snapshot = { pre_dirty = {}, pre_tick = {} }
    for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buffer) and vim.bo[buffer].buftype == "" then
            snapshot.pre_dirty[buffer] = vim.bo[buffer].modified == true
            if vim.api.nvim_buf_is_loaded(buffer) then
                snapshot.pre_tick[buffer] = vim.api.nvim_buf_get_changedtick(buffer)
            end
        end
    end
    return snapshot
end

--- Applies every `{ client, edit }` entry collected from `workspace/will*Files`.
function M.apply_collected_edits(collected_edits)
    for _, entry in ipairs(collected_edits) do
        vim.lsp.util.apply_workspace_edit(entry.edit, entry.client.offset_encoding or "utf-16")
    end
end

--- Autosaves buffers modified by LSP `WorkspaceEdit`s that were clean prior to
--- the edit, and warns about any pre-dirty buffers that were also edited.
function M.autosave_edited_buffers(snapshot)
    local ava_review = require("ava-review")
    for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buffer) and vim.api.nvim_buf_is_loaded(buffer) and vim.bo[buffer].buftype == "" then
            local previous_tick = snapshot.pre_tick[buffer]
            local current_tick = vim.api.nvim_buf_get_changedtick(buffer)
            local was_edited = previous_tick == nil or current_tick ~= previous_tick
            if was_edited and vim.bo[buffer].modified then
                if snapshot.pre_dirty[buffer] then
                    local name = vim.api.nvim_buf_get_name(buffer)
                    ava_review.warn(("Buffer %s had unsaved changes before LSP edits; save manually."):format(name))
                else
                    vim.api.nvim_buf_call(buffer, function()
                        pcall(vim.cmd, "silent update")
                    end)
                end
            end
        end
    end
end

local function compute_renamed_target(
    normalized_buffer_path,
    old_absolute_path,
    old_real_path,
    new_absolute_path,
    is_directory
)
    if not is_directory then
        if
            normalized_buffer_path == old_absolute_path
            or (old_real_path ~= nil and normalized_buffer_path == old_real_path)
        then
            return new_absolute_path
        end
        return nil
    end
    local old_prefix = old_absolute_path .. "/"
    if normalized_buffer_path:sub(1, #old_prefix) == old_prefix then
        return new_absolute_path .. "/" .. normalized_buffer_path:sub(#old_prefix + 1)
    end
    if old_real_path ~= nil then
        local real_prefix = old_real_path .. "/"
        if normalized_buffer_path:sub(1, #real_prefix) == real_prefix then
            return new_absolute_path .. "/" .. normalized_buffer_path:sub(#real_prefix + 1)
        end
    end
    return nil
end

local function clear_unloaded_target_buffer(target_path, excluded_buffer)
    local normalized_target_path = clients.normalize_path(target_path)
    for _, other_buffer in ipairs(vim.api.nvim_list_bufs()) do
        if
            other_buffer ~= excluded_buffer
            and vim.api.nvim_buf_is_valid(other_buffer)
            and not vim.api.nvim_buf_is_loaded(other_buffer)
            and not vim.bo[other_buffer].modified
        then
            local other_name = vim.api.nvim_buf_get_name(other_buffer)
            if other_name ~= "" and clients.normalize_path(other_name) == normalized_target_path then
                pcall(vim.api.nvim_buf_delete, other_buffer, { force = true })
            end
        end
    end
end

--- Updates open Neovim buffer names after `old_absolute_path` moves to
--- `new_absolute_path` (exact file match or strict directory prefix match with
--- `/` boundary).
function M.rename_open_buffers(old_absolute_path, old_real_path, new_absolute_path, is_directory)
    for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buffer) and vim.bo[buffer].buftype == "" then
            local buffer_name = vim.api.nvim_buf_get_name(buffer)
            if buffer_name ~= "" then
                local normalized_buffer_path = clients.normalize_path(buffer_name)
                local target_path = compute_renamed_target(
                    normalized_buffer_path,
                    old_absolute_path,
                    old_real_path,
                    new_absolute_path,
                    is_directory
                )
                if target_path ~= nil then
                    local was_modified = vim.bo[buffer].modified == true
                    clear_unloaded_target_buffer(target_path, buffer)
                    local was_renamed = pcall(vim.api.nvim_buf_set_name, buffer, target_path)
                    if was_renamed and not was_modified and vim.api.nvim_buf_is_loaded(buffer) then
                        vim.api.nvim_buf_call(buffer, function()
                            pcall(vim.cmd, "silent edit!")
                        end)
                    end
                end
            end
        end
    end
end

--- Removes a temporary cold-start buffer if it is still valid and unmodified.
function M.cleanup_temp_buffer(temporary_buffer)
    if temporary_buffer and vim.api.nvim_buf_is_valid(temporary_buffer) and not vim.bo[temporary_buffer].modified then
        pcall(vim.api.nvim_buf_delete, temporary_buffer, { force = true })
    end
end

return M
