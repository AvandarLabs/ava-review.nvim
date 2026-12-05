-- Self-contained native Neovim LSP file rename and create operations.
local buffers = require("ava-review.lsp_files.buffers")
local clients = require("ava-review.lsp_files.clients")

local M = {}

local PROCEED_CHOICE = "Proceed with rename without full LSP import updates"
local CANCEL_CHOICE = "Cancel rename"

local function invoke_done(on_done, is_ok, error_message)
    if type(on_done) == "function" then
        on_done(is_ok, error_message)
    end
end

local function is_same_fs_entry(stat_a, stat_b)
    return stat_a ~= nil and stat_b ~= nil and stat_a.dev == stat_b.dev and stat_a.ino == stat_b.ino
end

local function validate_rename_paths(old_absolute_path, new_absolute_path)
    if old_absolute_path == new_absolute_path then
        return nil, "Source and destination paths are identical"
    end
    local old_stat = vim.uv.fs_lstat(old_absolute_path)
    if not old_stat then
        return nil, ("Source path does not exist: %s"):format(old_absolute_path)
    end
    local is_directory = old_stat.type == "directory"
    if is_directory and new_absolute_path:sub(1, #old_absolute_path + 1) == old_absolute_path .. "/" then
        return nil, "Cannot move a directory inside itself"
    end
    local new_stat = vim.uv.fs_lstat(new_absolute_path)
    local is_case_only = false
    if new_stat ~= nil then
        if is_same_fs_entry(old_stat, new_stat) and old_absolute_path:lower() == new_absolute_path:lower() then
            is_case_only = true
        else
            return nil, ("Destination already exists: %s"):format(new_absolute_path)
        end
    end
    return { is_directory = is_directory, is_case_only = is_case_only }, nil
end

local function perform_fs_rename(old_absolute_path, new_absolute_path, is_case_only)
    vim.fn.mkdir(vim.fs.dirname(new_absolute_path), "p")
    if not is_case_only then
        local did_rename, rename_error = vim.uv.fs_rename(old_absolute_path, new_absolute_path)
        return did_rename ~= nil, rename_error
    end
    local temporary_absolute_path = ("%s.ava-review-rename-tmp-%d"):format(old_absolute_path, vim.uv.hrtime())
    local did_move_to_temp, first_rename_error = vim.uv.fs_rename(old_absolute_path, temporary_absolute_path)
    if not did_move_to_temp then
        return false, first_rename_error
    end
    local did_move_to_target, second_rename_error = vim.uv.fs_rename(temporary_absolute_path, new_absolute_path)
    if not did_move_to_target then
        vim.uv.fs_rename(temporary_absolute_path, old_absolute_path)
        return false, second_rename_error
    end
    return true, nil
end

local function format_failures_summary(failures)
    local parts = {}
    for _, failure in ipairs(failures) do
        parts[#parts + 1] = ("%s (%s)"):format(failure.client_name, failure.reason)
    end
    return table.concat(parts, ", ")
end

local function complete_rename(state, on_done)
    local snapshot = buffers.create_dirty_snapshot()
    buffers.apply_collected_edits(state.collected_edits)
    local old_real_path = vim.uv.fs_realpath(state.old_absolute_path)
    local did_move, move_error =
        perform_fs_rename(state.old_absolute_path, state.new_absolute_path, state.is_case_only)
    if not did_move then
        buffers.cleanup_temp_buffer(state.temporary_buffer)
        return invoke_done(on_done, false, tostring(move_error or "Failed to rename path"))
    end
    buffers.rename_open_buffers(state.old_absolute_path, old_real_path, state.new_absolute_path, state.is_directory)
    buffers.autosave_edited_buffers(snapshot)
    buffers.cleanup_temp_buffer(state.temporary_buffer)
    clients.notify_did_operation(
        "didRename",
        "workspace/didRenameFiles",
        { state.old_absolute_path, state.new_absolute_path },
        state.is_directory,
        state.params
    )
    invoke_done(on_done, true, nil)
end

local function request_will_rename_edits(old_absolute_path, new_absolute_path, is_directory, params, options, ava_review)
    local attach_timeout = options.attach_timeout_ms
    if attach_timeout == nil then
        attach_timeout = ava_review.config.lsp_attach_timeout_ms or 3000
    end
    local operation_timeout_ms = options.timeout_ms or ava_review.config.lsp_file_ops_timeout_ms or 30000
    local matching_clients, temporary_buffer =
        clients.ensure_rename_clients(old_absolute_path, new_absolute_path, is_directory, attach_timeout)
    if #matching_clients == 0 then
        return {}, {}, temporary_buffer
    end
    vim.api.nvim_echo({ { "Ava Review: Updating imports via LSP...", "AvaReviewMuted" } }, false, {})
    local collected_edits, failures =
        clients.collect_will_edits(matching_clients, "workspace/willRenameFiles", params, operation_timeout_ms)
    vim.api.nvim_echo({ { "" } }, false, {})
    return collected_edits, failures, temporary_buffer
end

--- Renames or moves `old_raw_path` to `new_raw_path` with native LSP
--- `willRenameFiles` / `didRenameFiles` updates, case-only rename handling, and
--- open-buffer path syncing. Calls `on_done(is_ok, error_message)` when
--- finished (asynchronously if an LSP failure prompts the user).
function M.rename(old_raw_path, new_raw_path, options, on_done)
    local rename_options = options or {}
    local ava_review = require("ava-review")
    local old_absolute_path = clients.normalize_path(old_raw_path)
    local new_absolute_path = clients.normalize_path(new_raw_path)
    local info, validation_error = validate_rename_paths(old_absolute_path, new_absolute_path)
    if not info then
        return invoke_done(on_done, false, validation_error)
    end
    local params = {
        files = {
            { oldUri = vim.uri_from_fname(old_absolute_path), newUri = vim.uri_from_fname(new_absolute_path) },
        },
    }
    local collected_edits, failures, temporary_buffer =
        request_will_rename_edits(old_absolute_path, new_absolute_path, info.is_directory, params, rename_options, ava_review)
    local state = {
        old_absolute_path = old_absolute_path,
        new_absolute_path = new_absolute_path,
        is_directory = info.is_directory,
        is_case_only = info.is_case_only,
        params = params,
        collected_edits = collected_edits,
        temporary_buffer = temporary_buffer,
    }
    if #failures == 0 then
        return complete_rename(state, on_done)
    end
    local summary = format_failures_summary(failures)
    ava_review.warn(("LSP willRenameFiles failed for %s"):format(summary))
    vim.ui.select({ PROCEED_CHOICE, CANCEL_CHOICE }, { prompt = ("LSP error (%s):"):format(summary) }, function(choice)
        if choice ~= PROCEED_CHOICE then
            buffers.cleanup_temp_buffer(temporary_buffer)
            return invoke_done(on_done, false, "Rename cancelled by user")
        end
        complete_rename(state, on_done)
    end)
end

local function create_empty_file(target_absolute_path)
    vim.fn.mkdir(vim.fs.dirname(target_absolute_path), "p")
    local file_descriptor, open_error = vim.uv.fs_open(target_absolute_path, "w", 438)
    if not file_descriptor then
        return false, tostring(open_error or "Failed to create file")
    end
    vim.uv.fs_close(file_descriptor)
    return true, nil
end

--- Creates a new file or directory at `target_raw_path`, applying LSP
--- `willCreateFiles` edits and sending `didCreateFiles` for regular files.
--- Calls `on_done(is_ok, error_message)` with the outcome.
function M.create(target_raw_path, is_directory, options, on_done)
    local create_options = options or {}
    local ava_review = require("ava-review")
    local target_absolute_path = clients.normalize_path(target_raw_path)
    if vim.uv.fs_lstat(target_absolute_path) ~= nil then
        return invoke_done(on_done, false, ("Destination already exists: %s"):format(target_absolute_path))
    end
    if is_directory then
        vim.fn.mkdir(target_absolute_path, "p")
        local created_stat = vim.uv.fs_stat(target_absolute_path)
        if not created_stat or created_stat.type ~= "directory" then
            return invoke_done(on_done, false, ("Failed to create directory: %s"):format(target_absolute_path))
        end
        return invoke_done(on_done, true, nil)
    end
    local operation_timeout_ms = create_options.timeout_ms or ava_review.config.lsp_file_ops_timeout_ms or 30000
    local params = { files = { { uri = vim.uri_from_fname(target_absolute_path) } } }
    local matching_clients = clients.find_matching_clients("willCreate", { target_absolute_path }, false)
    local collected_edits, failures =
        clients.collect_will_edits(matching_clients, "workspace/willCreateFiles", params, operation_timeout_ms)
    if #failures > 0 then
        ava_review.warn(
            ("LSP willCreateFiles failed for %s; proceeding with file creation"):format(
                format_failures_summary(failures)
            )
        )
    end
    local snapshot = buffers.create_dirty_snapshot()
    local was_created, create_error = create_empty_file(target_absolute_path)
    if not was_created then
        return invoke_done(on_done, false, create_error)
    end
    buffers.apply_collected_edits(collected_edits)
    buffers.autosave_edited_buffers(snapshot)
    clients.notify_did_operation("didCreate", "workspace/didCreateFiles", { target_absolute_path }, false, params)
    invoke_done(on_done, true, nil)
end

return M
