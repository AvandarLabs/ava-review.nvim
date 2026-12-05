-- LSP file rename specs: willRename/didRename, case-only APFS, directory prefix boundaries, and partial client failures.
local function create_workspace_edit_client(worktree, caller_path, start_character, end_character, new_text, recorded)
    return {
        id = 101,
        name = "tsserver",
        offset_encoding = "utf-16",
        config = { root_dir = worktree },
        server_capabilities = {
            workspace = {
                fileOperations = {
                    willRename = { filters = { { scheme = "file", pattern = { glob = "**/*.ts", matches = "file" } } } },
                    didRename = { filters = { { scheme = "file", pattern = { glob = "**/*.ts", matches = "file" } } } },
                },
            },
        },
        request_sync = function(_, method, params, timeout_ms)
            recorded.will[#recorded.will + 1] = { method = method, params = params, timeout_ms = timeout_ms }
            return {
                result = {
                    changes = {
                        [vim.uri_from_fname(caller_path)] = {
                            {
                                range = { start = { line = 0, character = start_character }, ["end"] = { line = 0, character = end_character } },
                                newText = new_text,
                            },
                        },
                    },
                },
            }
        end,
        notify = function(_, method, params)
            recorded.did[#recorded.did + 1] = { method = method, params = params }
        end,
    }
end

local function test_file_rename_emits_lsp_events_and_autosaves_edits(context)
    local worktree = context.create_temp_worktree()
    local old_path, new_path, caller_path = worktree .. "/src/old.ts", worktree .. "/moved/nested/new.ts", worktree .. "/src/caller.ts"
    context.write_lines(old_path, { "export const answer = 42;" })
    context.write_lines(caller_path, { 'import { answer } from "./old";' })
    local old_buffer, caller_buffer = context.open_buffer(old_path), context.open_buffer(caller_path)

    context.ava_review.setup({ lsp_file_ops_timeout_ms = 23456, lsp_attach_timeout_ms = 200 })
    local recorded = { will = {}, did = {} }
    local fake_client = create_workspace_edit_client(worktree, caller_path, 23, 30, '"../moved/nested/new"', recorded)
    local poll_count = 0
    vim.lsp.get_clients = function()
        poll_count = poll_count + 1
        return poll_count >= 2 and { fake_client } or {}
    end

    local is_rename_ok, rename_error
    context.lsp_files.rename(old_path, new_path, {}, function(is_ok, error_message)
        is_rename_ok, rename_error = is_ok, error_message
    end)

    assert(is_rename_ok == true and rename_error == nil, "rename should succeed: " .. tostring(rename_error))
    assert(poll_count >= 2, "rename waits using ava_review.config.lsp_attach_timeout_ms when attach_timeout_ms is omitted")
    assert(#recorded.will == 1 and recorded.will[1].method == "workspace/willRenameFiles" and recorded.will[1].timeout_ms == 23456)
    assert(recorded.will[1].params.files[1].oldUri == vim.uri_from_fname(old_path) and recorded.will[1].params.files[1].newUri == vim.uri_from_fname(new_path))
    assert(vim.uv.fs_stat(old_path) == nil and vim.uv.fs_stat(new_path) ~= nil)
    assert(vim.fn.readfile(new_path)[1] == "export const answer = 42;")
    assert(vim.fn.readfile(caller_path)[1] == 'import { answer } from "../moved/nested/new";')
    assert(vim.bo[caller_buffer].modified == false and vim.api.nvim_buf_get_name(old_buffer) == new_path)
    assert(#recorded.did == 1 and recorded.did[1].method == "workspace/didRenameFiles")

    pcall(vim.api.nvim_buf_delete, old_buffer, { force = true })
    pcall(vim.api.nvim_buf_delete, caller_buffer, { force = true })
    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

local function test_case_only_rename_updates_buffer_and_disk(context)
    local worktree = context.create_temp_worktree()
    local upper_path, lower_path = worktree .. "/src/Foo.ts", worktree .. "/src/foo.ts"
    context.write_lines(upper_path, { "export const name = 'Foo';" })
    local source_buffer = context.open_buffer(upper_path)

    vim.lsp.get_clients = function()
        return {}
    end
    local is_rename_ok, rename_error
    context.lsp_files.rename(upper_path, lower_path, { attach_timeout_ms = 0 }, function(is_ok, error_message)
        is_rename_ok, rename_error = is_ok, error_message
    end)

    assert(is_rename_ok == true and rename_error == nil, "case-only rename should succeed: " .. tostring(rename_error))
    local entries = context.list_directory_entries(worktree .. "/src")
    assert(entries["foo.ts"] == true and entries["Foo.ts"] == nil, "directory listing updated to lowercase foo.ts")
    assert(vim.api.nvim_buf_get_name(source_buffer) == lower_path, "open buffer renamed to foo.ts")

    pcall(vim.api.nvim_buf_delete, source_buffer, { force = true })
    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

local function test_directory_rename_respects_prefix_boundaries(context)
    local worktree = context.create_temp_worktree()
    local api_file, extra_file = worktree .. "/src/api/index.ts", worktree .. "/src/api-extra/other.ts"
    context.write_lines(api_file, { "export const api = true;" })
    context.write_lines(extra_file, { "export const extra = true;" })
    local api_buffer, extra_buffer = context.open_buffer(api_file), context.open_buffer(extra_file)

    vim.lsp.get_clients = function()
        return {}
    end
    local is_rename_ok, rename_error
    context.lsp_files.rename(worktree .. "/src/api", worktree .. "/src/v2/api", { attach_timeout_ms = 0 }, function(is_ok, error_message)
        is_rename_ok, rename_error = is_ok, error_message
    end)

    assert(is_rename_ok == true and rename_error == nil, "directory rename should succeed: " .. tostring(rename_error))
    assert(vim.uv.fs_stat(worktree .. "/src/v2/api/index.ts") ~= nil and vim.uv.fs_stat(worktree .. "/src/api") == nil)
    assert(vim.uv.fs_stat(extra_file) ~= nil and vim.api.nvim_buf_get_name(api_buffer) == worktree .. "/src/v2/api/index.ts")
    assert(vim.api.nvim_buf_get_name(extra_buffer) == extra_file, "api-extra buffer untouched")

    local is_self_rename_ok, self_rename_error
    context.lsp_files.rename(worktree .. "/src/v2/api", worktree .. "/src/v2/api/sub", { attach_timeout_ms = 0 }, function(is_ok, error_message)
        is_self_rename_ok, self_rename_error = is_ok, error_message
    end)
    assert(is_self_rename_ok == false and self_rename_error ~= nil, "moving directory into itself must fail")

    pcall(vim.api.nvim_buf_delete, api_buffer, { force = true })
    pcall(vim.api.nvim_buf_delete, extra_buffer, { force = true })
    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

local function setup_partial_timeout_clients(context)
    local worktree = context.create_temp_worktree()
    local old_path, new_path, caller_path = worktree .. "/src/a.ts", worktree .. "/src/b.ts", worktree .. "/src/caller.ts"
    context.write_lines(old_path, { "export const a = 1;" })
    context.write_lines(caller_path, { 'import { a } from "./a";' })
    local caller_buffer = context.open_buffer(caller_path)

    local state = { did_rename_count = 0, warnings = {} }
    require("ava-review.notify").set_listener(function(kind, message)
        if kind == "warn" then
            state.warnings[#state.warnings + 1] = "ava-review: " .. message
        end
    end)
    local recorded = { will = {}, did = {} }
    local client_ok = create_workspace_edit_client(worktree, caller_path, 18, 23, '"./b"', recorded)
    client_ok.notify = function()
        state.did_rename_count = state.did_rename_count + 1
    end
    local client_timeout = {
        id = 202,
        name = "eslint",
        offset_encoding = "utf-16",
        config = { root_dir = worktree },
        server_capabilities = { workspace = { fileOperations = { willRename = true, didRename = true } } },
        request_sync = function()
            return nil, "timeout"
        end,
        notify = function()
            state.did_rename_count = state.did_rename_count + 1
        end,
    }
    vim.lsp.get_clients = function()
        return { client_ok, client_timeout }
    end
    return worktree, old_path, new_path, caller_path, caller_buffer, state
end

local function test_partial_lsp_timeout_cancel_leaves_workspace_untouched(context)
    local worktree, old_path, new_path, caller_path, caller_buffer, state = setup_partial_timeout_clients(context)
    local was_select_called = false
    vim.ui.select = function(items, _, on_choice)
        was_select_called = true
        assert(#items == 2, "select offers proceed and cancel")
        on_choice("Cancel rename")
    end

    local is_cancel_ok
    context.lsp_files.rename(old_path, new_path, { attach_timeout_ms = 0 }, function(is_ok)
        is_cancel_ok = is_ok
    end)

    assert(was_select_called == true, "vim.ui.select prompted on client timeout")
    assert(#state.warnings >= 1 and state.warnings[1]:find("eslint", 1, true) ~= nil, "warning names failing client")
    assert(is_cancel_ok == false and vim.uv.fs_stat(old_path) ~= nil and vim.uv.fs_stat(new_path) == nil)
    assert(vim.fn.readfile(caller_path)[1] == 'import { a } from "./a";')
    assert(vim.api.nvim_buf_get_lines(caller_buffer, 0, -1, false)[1] == 'import { a } from "./a";')
    assert(state.did_rename_count == 0, "didRenameFiles not sent on cancel")

    pcall(vim.api.nvim_buf_delete, caller_buffer, { force = true })
    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

local function test_partial_lsp_timeout_confirm_proceeds_with_rename(context)
    local worktree, old_path, new_path, caller_path, caller_buffer, state = setup_partial_timeout_clients(context)
    vim.ui.select = function(_, _, on_choice)
        on_choice("Proceed with rename without full LSP import updates")
    end

    local is_proceed_ok, proceed_error
    context.lsp_files.rename(old_path, new_path, { attach_timeout_ms = 0 }, function(is_ok, error_message)
        is_proceed_ok, proceed_error = is_ok, error_message
    end)

    assert(is_proceed_ok == true and proceed_error == nil, "confirming proceeds: " .. tostring(proceed_error))
    assert(vim.uv.fs_stat(old_path) == nil and vim.uv.fs_stat(new_path) ~= nil)
    assert(vim.fn.readfile(caller_path)[1] == 'import { a } from "./b";')
    assert(state.did_rename_count == 2, "didRenameFiles sent after confirm")

    pcall(vim.api.nvim_buf_delete, caller_buffer, { force = true })
    vim.fn.delete(worktree, "rf")
    context.restore_stubs()
end

return function(context)
    test_file_rename_emits_lsp_events_and_autosaves_edits(context)
    test_case_only_rename_updates_buffer_and_disk(context)
    test_directory_rename_respects_prefix_boundaries(context)
    test_partial_lsp_timeout_cancel_leaves_workspace_untouched(context)
    test_partial_lsp_timeout_confirm_proceeds_with_rename(context)
end
