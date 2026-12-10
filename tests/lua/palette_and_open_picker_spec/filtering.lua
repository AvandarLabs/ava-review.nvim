-- Executable-only Command Palette filtering across pending tabs, session modes,
-- read-only fallback, unsent local comments, changed files, and stream rows.
local function with_changed_worktree_buffer(callback)
    local previous_buffer = vim.api.nvim_get_current_buf()
    local changed_buffer = vim.api.nvim_create_buf(false, true)
    local original_diff = package.loaded["ava-review.views.diff"]
    package.loaded["ava-review.views.diff"] = {
        buffer_to_changed_path = function(_session, buffer)
            return buffer == changed_buffer and "lua/app.lua" or nil
        end,
    }
    vim.api.nvim_win_set_buf(0, changed_buffer)
    local is_ok, call_error = pcall(callback)
    package.loaded["ava-review.views.diff"] = original_diff
    vim.api.nvim_win_set_buf(0, previous_buffer)
    pcall(vim.api.nvim_buf_delete, changed_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function create_stream_session_fixture(tab)
    local stream_render = require("ava-review.render.stream")
    local stream_layout = stream_render.create_layout_from_stream({
        mode = "unified",
        rows = {
            { kind = "file", path = "lua/app.lua", additions = 1, deletions = 0, viewed = "UNVIEWED", folded = false },
            { kind = "hunk", path = "lua/app.lua", header = "@@ -0,0 +1,1 @@", target = 1 },
            { kind = "line", path = "lua/app.lua", right = { line = 1, text = "local x = 1", change = "added", words = {} }, target = 1 },
        },
    })
    local stream_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(stream_buffer, 0, -1, false, stream_layout.columns[1].lines)
    local stub_session = {
        number = 7,
        repo = "octo/widgets",
        tab = tab,
        mode = "pr",
        stream = { buffers = { main = stream_buffer }, layout = stream_layout },
    }
    return stream_buffer, stub_session
end

local function test_pending_checkout_tab_exposes_close_without_session_commands(context)
    context.with_stubbed_session_methods({
        has_pending_tab = function()
            return true
        end,
    }, function()
        context.ava_review.command({})
        local pending_ids = context.extract_visible_command_ids(context.helpers.palette_results_text())
        assert(vim.deep_equal(pending_ids, { "open", "local", "agent", "close", "keys" }), vim.inspect(pending_ids))
        context.wizard.close()
    end)
end

local function test_linked_pr_outside_diff_hides_comment_suggest_and_zero_unsent_send(context)
    local tab = vim.api.nvim_get_current_tabpage()
    context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab, mode = "pr", view = { localUnsentCount = 0 } }, function()
        context.ava_review.command({})
        local pr_panel_ids = context.extract_visible_command_ids(context.helpers.palette_results_text())
        assert(
            vim.deep_equal(pr_panel_ids, {
                "open", "local", "sync", "toggle", "panel", "reset-layout", "stream", "comment-mode", "expand",
                "summary", "conversation", "pr-comment", "submit", "push", "agent", "prepass", "close", "keys",
            }),
            vim.inspect(pr_panel_ids)
        )
        context.wizard.close()
    end)

    context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab, mode = "pr", view = { localUnsentCount = 2 } }, function()
        context.ava_review.command({})
        local ids_with_unsent = context.extract_visible_command_ids(context.helpers.palette_results_text())
        assert(vim.tbl_contains(ids_with_unsent, "send"), "send appears when localUnsentCount > 0")
        context.wizard.close()
    end)
end

local function test_unlinked_local_review_hides_pr_only_commands_in_changed_file(context)
    local tab = vim.api.nvim_get_current_tabpage()
    with_changed_worktree_buffer(function()
        context.with_tab_session({ mode = "local", tab = tab, view = { localUnsentCount = 0 } }, function()
            context.ava_review.command({})
            local local_ids = context.extract_visible_command_ids(context.helpers.palette_results_text())
            assert(vim.tbl_contains(local_ids, "sync") and vim.tbl_contains(local_ids, "conversation") and vim.tbl_contains(local_ids, "comment"))
            assert(not vim.tbl_contains(local_ids, "submit") and not vim.tbl_contains(local_ids, "push"))
            assert(not vim.tbl_contains(local_ids, "suggest") and not vim.tbl_contains(local_ids, "comment-mode"))
            context.wizard.close()
        end)

        context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab, mode = "pr", view = { localUnsentCount = 0 } }, function()
            context.ava_review.command({})
            local diff_ids = context.extract_visible_command_ids(context.helpers.palette_results_text())
            assert(vim.tbl_contains(diff_ids, "comment") and vim.tbl_contains(diff_ids, "suggest"))
            context.wizard.close()
        end)
    end)
end

local function test_read_only_crashed_session_hides_rpc_commands_unless_cached_or_live(context)
    local tab = vim.api.nvim_get_current_tabpage()
    local cached_conversation_buffer = vim.api.nvim_create_buf(false, true)
    local live_agent_buffer = vim.api.nvim_create_buf(false, true)
    local is_read_only_ok, read_only_error = pcall(function()
        context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab, mode = "pr", is_read_only = true, view = { localUnsentCount = 3 } }, function()
            context.ava_review.command({})
            local read_only_minimal_ids = context.extract_visible_command_ids(context.helpers.palette_results_text())
            assert(vim.deep_equal(read_only_minimal_ids, { "open", "local", "toggle", "panel", "reset-layout", "expand", "close", "keys" }), vim.inspect(read_only_minimal_ids))
            context.wizard.close()
        end)

        context.with_tab_session({
            number = 7,
            repo = "octo/widgets",
            tab = tab,
            mode = "pr",
            is_read_only = true,
            conversation = { buf = cached_conversation_buffer },
            agent = { buf = live_agent_buffer, job = 55, exited = false },
        }, function()
            context.ava_review.command({})
            local read_only_cached_ids = context.extract_visible_command_ids(context.helpers.palette_results_text())
            assert(
                vim.deep_equal(read_only_cached_ids, { "open", "local", "toggle", "panel", "reset-layout", "expand", "summary", "conversation", "agent", "close", "keys" }),
                vim.inspect(read_only_cached_ids)
            )
            context.wizard.close()
        end)
    end)
    pcall(vim.api.nvim_buf_delete, cached_conversation_buffer, { force = true })
    pcall(vim.api.nvim_buf_delete, live_agent_buffer, { force = true })
    if not is_read_only_ok then
        error(read_only_error, 0)
    end
end

local function test_stream_rows_gate_comment_scopes_and_hide_worktree_suggest(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local tab = vim.api.nvim_get_current_tabpage()
    local previous_buffer = vim.api.nvim_get_current_buf()
    local stream_buffer, stub_session = create_stream_session_fixture(tab)
    vim.api.nvim_win_set_buf(0, stream_buffer)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    local recorded_options = nil
    local is_ok, call_error = pcall(function()
        context.with_tab_session(stub_session, function()
            context.with_stubbed_session_methods({
                comment_current = function(options)
                    recorded_options = options
                end,
            }, function()
                ava_review.command({})
                local header_ids = context.extract_visible_command_ids(helpers.palette_results_text())
                assert(vim.tbl_contains(header_ids, "comment") and not vim.tbl_contains(header_ids, "suggest"))

                context.select_palette_command("comment")
                local header_step_text = helpers.current_text()
                assert(header_step_text:find("▸ File-Level Comment  [file]", 1, true) ~= nil)
                assert(header_step_text:find("[line]", 1, true) == nil and header_step_text:find("[suggest]", 1, true) == nil)
                helpers.press_key("<CR>")
                assert(not wizard.is_open() and recorded_options ~= nil and recorded_options.file == true)

                vim.api.nvim_win_set_cursor(0, { 3, 0 })
                ava_review.command({})
                assert(not vim.tbl_contains(context.extract_visible_command_ids(helpers.palette_results_text()), "suggest"))
                context.select_palette_command("comment")
                local diff_step_text = helpers.current_text()
                assert(diff_step_text:find("▸ Line / Selection Comment  [line]", 1, true) ~= nil)
                assert(diff_step_text:find("[file]", 1, true) ~= nil and diff_step_text:find("[suggest]", 1, true) ~= nil)
                wizard.close()
            end)
        end)
    end)
    vim.api.nvim_win_set_buf(0, previous_buffer)
    pcall(vim.api.nvim_buf_delete, stream_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

return function(context)
    test_pending_checkout_tab_exposes_close_without_session_commands(context)
    test_linked_pr_outside_diff_hides_comment_suggest_and_zero_unsent_send(context)
    test_unlinked_local_review_hides_pr_only_commands_in_changed_file(context)
    test_read_only_crashed_session_hides_rpc_commands_unless_cached_or_live(context)
    test_stream_rows_gate_comment_scopes_and_hide_worktree_suggest(context)
end
