-- LSP file create specs, symlinked willCreate root matching, and unloaded target buffer E95 guard.
local function create_fake_create_client(client_id, root_directory, events)
    return {
        id = client_id,
        name = "tsserver",
        offset_encoding = "utf-16",
        config = { root_dir = root_directory },
        server_capabilities = { workspace = { fileOperations = { willCreate = true, didCreate = true } } },
        request_sync = function(_, method, params, timeout_ms)
            events[#events + 1] = { kind = "request", method = method, params = params, timeout_ms = timeout_ms }
            return { result = nil }
        end,
        notify = function(_, method, params)
            events[#events + 1] = { kind = "notify", method = method, params = params }
        end,
    }
end

local function test_create_file_and_directory_emits_lsp_events_and_uses_configured_timeout(context)
    local worktree = context.create_temp_worktree()
    local created_file = worktree .. "/nested/deep/new_file.ts"
    local created_directory = worktree .. "/nested/new_dir"
    local events = {}
    context.ava_review.setup({ lsp_file_ops_timeout_ms = 12345 })
    local fake_client = create_fake_create_client(301, worktree, events)
    vim.lsp.get_clients = function()
        return { fake_client }
    end

    local is_file_ok, file_error
    context.lsp_files.create(created_file, false, {}, function(is_ok, error_message)
        is_file_ok, file_error = is_ok, error_message
    end)
    assert(is_file_ok == true and file_error == nil, "create file succeeds: " .. tostring(file_error))
    assert(vim.uv.fs_stat(created_file).type == "file", "created empty file exists")
    assert(#events == 2 and events[1].method == "workspace/willCreateFiles" and events[2].method == "workspace/didCreateFiles")
    assert(events[1].timeout_ms == 12345, "create falls back to ava_review.config.lsp_file_ops_timeout_ms")

    local is_directory_ok, directory_error
    context.lsp_files.create(created_directory, true, {}, function(is_ok, error_message)
        is_directory_ok, directory_error = is_ok, error_message
    end)
    assert(is_directory_ok == true and directory_error == nil, "create directory succeeds: " .. tostring(directory_error))
    assert(vim.uv.fs_stat(created_directory).type == "directory", "created directory exists")

    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

local function test_create_refuses_existing_targets(context)
    local worktree = context.create_temp_worktree()
    local existing_file = worktree .. "/existing.ts"
    local existing_directory = worktree .. "/existing_dir"
    context.write_lines(existing_file, { "export const x = 1;" })
    vim.fn.mkdir(existing_directory, "p")
    vim.lsp.get_clients = function()
        return {}
    end

    local is_duplicate_file_ok, duplicate_file_error
    context.lsp_files.create(existing_file, false, {}, function(is_ok, error_message)
        is_duplicate_file_ok, duplicate_file_error = is_ok, error_message
    end)
    assert(is_duplicate_file_ok == false and duplicate_file_error ~= nil, "existing file creation refused")

    local is_duplicate_directory_ok, duplicate_directory_error
    context.lsp_files.create(existing_directory, true, {}, function(is_ok, error_message)
        is_duplicate_directory_ok, duplicate_directory_error = is_ok, error_message
    end)
    assert(is_duplicate_directory_ok == false and duplicate_directory_error ~= nil, "existing directory creation refused")

    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

local function test_symlinked_will_create_matches_root(context)
    local real_root = context.create_temp_worktree()
    local symlink_root = vim.fn.tempname()
    assert(vim.uv.fs_symlink(real_root, symlink_root, { dir = true }), "create symlink root")

    local events = {}
    local fake_client = create_fake_create_client(401, real_root, events)
    vim.lsp.get_clients = function()
        return { fake_client }
    end

    local nested_target = symlink_root .. "/deep/uncreated/new.ts"
    local is_create_ok, create_error
    context.lsp_files.create(nested_target, false, {}, function(is_ok, error_message)
        is_create_ok, create_error = is_ok, error_message
    end)
    assert(is_create_ok == true and create_error == nil, "symlinked willCreate succeeds: " .. tostring(create_error))
    assert(#events == 2 and events[1].method == "workspace/willCreateFiles", "symlinked path matched real_root client")

    vim.uv.fs_unlink(symlink_root)
    vim.fn.delete(real_root, "rf")
    context.restore_stubs()
end

local function test_rename_guards_unloaded_target_buffer_e95(context)
    local real_root = context.create_temp_worktree()
    local source_path = real_root .. "/rename_src.ts"
    local destination_path = real_root .. "/rename_dst.ts"
    context.write_lines(source_path, { "export const v = 1;" })
    local loaded_source_buffer = context.open_buffer(source_path)
    local stale_unloaded_destination_buffer = vim.fn.bufadd(destination_path)
    assert(not vim.api.nvim_buf_is_loaded(stale_unloaded_destination_buffer), "stale destination buffer is unloaded")

    vim.lsp.get_clients = function()
        return {}
    end
    local is_rename_ok, rename_error
    context.lsp_files.rename(source_path, destination_path, { attach_timeout_ms = 0 }, function(is_ok, error_message)
        is_rename_ok, rename_error = is_ok, error_message
    end)
    assert(is_rename_ok == true and rename_error == nil, "rename succeeds despite unloaded target buffer: " .. tostring(rename_error))
    assert(vim.api.nvim_buf_get_name(loaded_source_buffer) == destination_path, "open buffer renamed cleanly without E95")

    pcall(vim.api.nvim_buf_delete, loaded_source_buffer, { force = true })
    pcall(vim.api.nvim_buf_delete, stale_unloaded_destination_buffer, { force = true })
    vim.fn.delete(real_root, "rf")
    context.restore_stubs()
end

return function(context)
    test_create_file_and_directory_emits_lsp_events_and_uses_configured_timeout(context)
    test_create_refuses_existing_targets(context)
    test_symlinked_will_create_matches_root(context)
    test_rename_guards_unloaded_target_buffer_e95(context)
end
