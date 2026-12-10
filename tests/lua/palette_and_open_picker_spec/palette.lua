-- `:AvaReview` command schema validation, bare Command Palette dispatch, smart defaults, and direct args specs.
local function test_command_specs_validate_and_match_ava_review_subcommands(context)
    local ava_review, tui_schema, commands_schema = context.ava_review, context.tui_schema, context.commands_schema
    local specs = commands_schema.create_command_specs()
    local is_valid, validation_error = tui_schema.validate_command_specs(specs)
    assert(is_valid == true, "command specs valid: " .. tostring(validation_error))
    assert(#specs == 29 and vim.deep_equal(commands_schema.list_command_ids(), ava_review.subcommands))
    local are_aliases_valid, aliases_error = commands_schema.validate_command_aliases()
    assert(are_aliases_valid == true, "command aliases are valid: " .. tostring(aliases_error))
    assert(not vim.tbl_contains(ava_review.subcommands, "review"))

    local guide = commands_schema.find_command_spec("diff-guide")
    local summary = commands_schema.find_command_spec("prep-summary")
    local pdf = commands_schema.find_command_spec("walkthrough-pdf")
    assert(not guide.when({ has_session = true }))
    local context_with_artifacts = { has_session = true, companion = { artifacts = {
        summary = { status = "unreadable" }, walkthroughPdf = { status = "missing" },
    } } }
    assert(guide.when(context_with_artifacts))
    assert(summary.when(context_with_artifacts))
    assert(not pdf.when(context_with_artifacts))
    context_with_artifacts.companion.artifacts.walkthroughPdf.status = "ready"
    assert(pdf.when(context_with_artifacts))

    local summary_spec = commands_schema.find_command_spec("summary")
    assert(summary_spec ~= nil and summary_spec.label == "Open Diff Summary")
    local keys_spec = commands_schema.find_command_spec("keys")
    assert(keys_spec ~= nil and keys_spec.label == "Keyboard Shortcuts" and keys_spec.requires_session == false)
    local agent_spec = commands_schema.find_command_spec("agent")
    assert(agent_spec ~= nil and agent_spec.label == "Coding Agent Panel" and agent_spec.requires_session == false)
    local stream_spec = commands_schema.find_command_spec("stream")
    assert(stream_spec ~= nil and stream_spec.label == "Full Branch Diff")
    local reset_layout_spec = commands_schema.find_command_spec("reset-layout")
    assert(reset_layout_spec ~= nil and reset_layout_spec.label == "Reset Layout" and reset_layout_spec.requires_session == true)
    local comment_mode_spec = commands_schema.find_command_spec("comment-mode")
    assert(comment_mode_spec ~= nil and comment_mode_spec.label == "Switch Comment Mode" and comment_mode_spec.requires_session == true)

    for _, spec in ipairs(specs) do
        assert(spec.label ~= spec.id, "label must be human-readable and distinct from id: " .. spec.id)
        assert(type(spec.help) == "string" and spec.help:match("%S") ~= nil, "help must be non-empty: " .. spec.id)
        assert(not spec.help:find("\226\128\148", 1, true), "help must not contain em dash: " .. spec.id)
    end
end

local function test_format_pr_updated_date_extracts_iso_date_or_falls_back_to_unknown(context)
    local commands_schema = context.commands_schema
    assert(commands_schema.format_pr_updated_date("2026-11-23T12:00:00Z") == "2026-11-23")
    assert(commands_schema.format_pr_updated_date("") == "unknown")
    assert(commands_schema.format_pr_updated_date(nil) == "unknown")
end

local function test_bare_ava_review_opens_palette_with_only_executable_commands_outside_session(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    ava_review.command({})
    assert(wizard.is_open() == true, "empty command dispatch opens floating Command Palette")

    local first_text = helpers.palette_results_text()
    assert(vim.deep_equal(context.extract_visible_command_ids(first_text), { "open", "local", "agent", "keys" }), vim.inspect(context.extract_visible_command_ids(first_text)))
    assert(first_text:find("▸ Open Pull Request  [open]", 1, true) ~= nil)
    assert(first_text:find("Pick an open pull request", 1, true) ~= nil and first_text:find("Review the current worktree", 1, true) == nil)

    helpers.press_key("j")
    local second_text = helpers.palette_results_text()
    assert(second_text:find("▸ Review Current Worktree  [local]", 1, true) ~= nil)
    assert(second_text:find("Review the current worktree", 1, true) ~= nil and second_text:find("Pick an open pull request", 1, true) == nil)

    wizard.close()
    assert(wizard.is_open() == false, "palette closed cleanly")

    local recorded = {}
    context.with_stubbed_session_methods({
        agent_current = function(provider)
            recorded[#recorded + 1] = provider
        end,
    }, function()
        ava_review.setup({ agent = "claude" })
        ava_review.command({})
        context.select_palette_command("agent")
        assert(wizard.is_open() and helpers.current_text():find("▸ Claude Code  [claude]", 1, true) ~= nil, "outside-session palette agent opens provider stepper")
        helpers.press_key("j<CR>")
        assert(not wizard.is_open() and vim.deep_equal(recorded, { "codex" }), "outside-session palette agent dispatches chosen provider")
    end)
end

local function with_base_diff_buffer(callback)
    local previous_buffer = vim.api.nvim_get_current_buf()
    local base_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, base_buffer)
    vim.b[base_buffer].ava_review_base_path = "README.md"
    local is_ok, call_error = pcall(callback, base_buffer)
    vim.api.nvim_win_set_buf(0, previous_buffer)
    pcall(vim.api.nvim_buf_delete, base_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function test_palette_toggle_and_agent_steppers_preselect_defaults(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    context.with_temp_view_mode("unified", function()
        with_base_diff_buffer(function()
            local tab = vim.api.nvim_get_current_tabpage()
            local recorded = {}
            context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab, mode = "pr" }, function()
                context.with_stubbed_session_methods({
                    set_view_mode = function(mode) recorded[#recorded + 1] = { method = "set_view_mode", mode = mode } end,
                    agent_current = function(provider) recorded[#recorded + 1] = { method = "agent_current", provider = provider } end,
                }, function()
                    ava_review.command({})
                    context.select_palette_command("toggle")
                    assert(wizard.is_open() and helpers.current_text():find("▸ Side-by-Side Split  [split]", 1, true) ~= nil)
                    helpers.press_key("<CR>")
                    assert(not wizard.is_open() and recorded[#recorded].mode == "split")

                    ava_review.setup({ agent = "codex" })
                    ava_review.command({})
                    context.select_palette_command("agent")
                    assert(wizard.is_open() and helpers.current_text():find("▸ Codex  [codex]", 1, true) ~= nil)
                    helpers.press_key("<CR>")
                    assert(not wizard.is_open() and recorded[#recorded].provider == "codex")
                end)
            end)
        end)
    end)
end

local function test_palette_comment_and_comment_mode_steppers_preselect_defaults(context)
    local helpers, ava_review, session, wizard = context.helpers, context.ava_review, context.session, context.wizard
    with_base_diff_buffer(function()
        local tab = vim.api.nvim_get_current_tabpage()
        local recorded = {}
        context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab, mode = "pr" }, function()
            context.with_stubbed_session_methods({
                comment_current = function(options) recorded[#recorded + 1] = { method = "comment_current", options = options } end,
                set_comment_mode_current = function(mode) recorded[#recorded + 1] = { method = "set_comment_mode_current", mode = mode } end,
            }, function()
                ava_review.command({})
                context.select_palette_command("comment")
                assert(wizard.is_open() and helpers.current_text():find("▸ Line / Selection Comment  [line]", 1, true) ~= nil)
                helpers.press_key("j<CR>")
                assert(not wizard.is_open() and recorded[#recorded].options.file == true)

                ava_review.command({})
                context.select_palette_command("comment-mode")
                assert(wizard.is_open() and helpers.current_text():find("▸ Local Agent Comments  [local]", 1, true) ~= nil)
                helpers.press_key("<CR>")
                assert(not wizard.is_open() and recorded[#recorded].mode == "local")

                session.by_tab[tab].compose_destination = "local"
                ava_review.command({})
                context.select_palette_command("comment-mode")
                assert(wizard.is_open() and helpers.current_text():find("▸ GitHub Comments  [github]", 1, true) ~= nil)
                helpers.press_key("<CR>")
                assert(not wizard.is_open() and recorded[#recorded].mode == "github")
            end)
        end)
    end)
end

local function test_direct_subcommand_args_bypass_modal_and_reject_invalid_values(context)
    local ava_review, wizard = context.ava_review, context.wizard
    local recorded = {}
    context.with_stubbed_session_methods({
        set_view_mode = function(mode) recorded[#recorded + 1] = { method = "set_view_mode", mode = mode } end,
        comment_current = function(options) recorded[#recorded + 1] = { method = "comment_current", options = options } end,
        set_comment_mode_current = function(mode) recorded[#recorded + 1] = { method = "set_comment_mode_current", mode = mode } end,
        agent_current = function(provider) recorded[#recorded + 1] = { method = "agent_current", provider = provider } end,
    }, function()
        ava_review.command({ "toggle", "split" })
        assert(not wizard.is_open() and recorded[#recorded].mode == "split")
        ava_review.command({ "comment", "file" })
        assert(not wizard.is_open() and recorded[#recorded].options.file == true)
        ava_review.command({ "comment", "suggest" })
        assert(not wizard.is_open() and recorded[#recorded].options.suggest == true)
        ava_review.command({ "comment-mode", "local" })
        assert(not wizard.is_open() and recorded[#recorded].mode == "local")
        ava_review.command({ "agent", "codex" })
        assert(not wizard.is_open() and recorded[#recorded].provider == "codex")

        for _, case in ipairs({
            { { "toggle", "invalid" }, "invalid diff view" },
            { { "comment", "invalid" }, "invalid comment scope" },
            { { "comment-mode", "invalid" }, "invalid comment mode" },
            { { "agent", "invalid" }, "invalid agent" },
        }) do
            context.clear_notifications()
            ava_review.command(case[1])
            assert(not wizard.is_open() and context.has_notification(case[2], vim.log.levels.ERROR), case[2])
        end
    end)
end

local function test_comment_smart_default_preselects_line_on_diff_line(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local tab = vim.api.nvim_get_current_tabpage()
    local recorded_options = nil
    with_base_diff_buffer(function()
        context.with_tab_session({ number = 7, repo = "octo/widgets", tab = tab }, function()
            context.with_stubbed_session_methods({
                comment_current = function(options)
                    recorded_options = options
                end,
            }, function()
                ava_review.command({})
                context.select_palette_command("comment")
                assert(wizard.is_open() and helpers.current_text():find("▸ Line / Selection Comment  [line]", 1, true) ~= nil)
                helpers.press_key("<CR>")
                assert(wizard.is_open() == false and (recorded_options == nil or (not recorded_options.file and not recorded_options.suggest)))
            end)
        end)
    end)
end

local function test_full_diff_command_hides_in_palette_when_stream_is_visible(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local tab = vim.api.nvim_get_current_tabpage()
    local stream_buffer = vim.api.nvim_create_buf(false, true)
    local file_buffer = vim.api.nvim_create_buf(false, true)
    local previous_buffer = vim.api.nvim_get_current_buf()

    local is_ok, call_error = pcall(context.with_tab_session, { number = 7, repo = "octo/widgets", tab = tab, stream = { buffers = { main = stream_buffer } } }, function()
        vim.api.nvim_win_set_buf(0, stream_buffer)
        ava_review.command({})
        assert(wizard.is_open() == true and helpers.palette_results_text():find("Full Branch Diff", 1, true) == nil)
        wizard.close()

        vim.api.nvim_win_set_buf(0, file_buffer)
        ava_review.command({})
        assert(wizard.is_open() == true and helpers.palette_results_text():find("Full Branch Diff  [stream]", 1, true) ~= nil)
        wizard.close()
    end)
    vim.api.nvim_win_set_buf(0, previous_buffer)
    pcall(vim.api.nvim_buf_delete, stream_buffer, { force = true })
    pcall(vim.api.nvim_buf_delete, file_buffer, { force = true })
    if not is_ok then
        error(call_error, 0)
    end
end

local function test_leader_a_palette_closes_immediately_on_ctrl_c(context)
    local helpers, wizard = context.helpers, context.wizard
    local origin_window = vim.api.nvim_get_current_win()
    helpers.press_key("<leader>a")
    assert(wizard.is_open() == true, "<leader>a opens floating Command Palette")
    helpers.press_key("i<C-c>")
    assert(wizard.is_open() == false and vim.api.nvim_get_current_win() == origin_window)
end

return function(context)
    test_command_specs_validate_and_match_ava_review_subcommands(context)
    test_format_pr_updated_date_extracts_iso_date_or_falls_back_to_unknown(context)
    test_bare_ava_review_opens_palette_with_only_executable_commands_outside_session(context)
    test_leader_a_palette_closes_immediately_on_ctrl_c(context)
    test_palette_toggle_and_agent_steppers_preselect_defaults(context)
    test_palette_comment_and_comment_mode_steppers_preselect_defaults(context)
    test_direct_subcommand_args_bypass_modal_and_reject_invalid_values(context)
    test_comment_smart_default_preselects_line_on_diff_line(context)
    test_full_diff_command_hides_in_palette_when_stream_is_visible(context)
end
