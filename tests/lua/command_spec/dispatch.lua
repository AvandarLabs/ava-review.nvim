local function test_unknown_and_invalid_subcommands_emit_errors_and_warn_notifies(ava_review, messages)
    ava_review.command({ "frobnicate" })
    assert(messages[1].level == vim.log.levels.ERROR, "an unknown subcommand is an error")
    assert(messages[1].text:find("unknown subcommand", 1, true), messages[1].text)
    ava_review.command({ "open", "abc" })
    assert(messages[2].level == vim.log.levels.ERROR, "open with invalid arg emits ERROR")
    assert(messages[2].text:find("invalid pull request", 1, true), "open with invalid arg mentions invalid pull request: " .. messages[2].text)
    ava_review.warn("watch out")
    assert(messages[3].level == vim.log.levels.WARN, "ava_review.warn emits WARN level")
    assert(messages[3].text == "ava-review: watch out", messages[3].text)
end

local function test_open_and_review_subcommands_open_pr_and_reject_invalid_args(ava_review, messages)
    local opened = {}
    package.loaded["ava-review.session"] = {
        open = function(number, repo)
            opened = { number = number, repo = repo }
        end,
    }
    ava_review.command({ "open", "https://github.com/octo/gadgets/pull/12" })
    assert(opened.number == 12 and opened.repo == "octo/gadgets", ":AvaReview open passes the URL's repository on: " .. vim.inspect(opened))
    opened = {}
    ava_review.command({ "review", "123" })
    assert(opened.number == 123 and opened.repo == nil, ":AvaReview review 123 opens pull request 123: " .. vim.inspect(opened))
    opened = {}
    ava_review.command({ "review", "#45" })
    assert(opened.number == 45 and opened.repo == nil, ":AvaReview review #45 opens pull request 45: " .. vim.inspect(opened))
    opened = {}
    ava_review.command({ "review", "https://github.com/octo/gadgets/pull/9/files" })
    assert(opened.number == 9 and opened.repo == "octo/gadgets", ":AvaReview review passes the URL's repository on: " .. vim.inspect(opened))
    local review_message_count = #messages
    ava_review.command({ "review", "abc" })
    assert(messages[review_message_count + 1].level == vim.log.levels.ERROR, "review with an invalid arg emits ERROR")
    assert(
        messages[review_message_count + 1].text:find("invalid pull request", 1, true),
        "review with an invalid arg matches open: " .. messages[review_message_count + 1].text
    )
    ava_review.command({ "review", "1", "extra" })
    assert(
        messages[review_message_count + 2].text:find("too many arguments", 1, true),
        "review rejects extra arguments: " .. messages[review_message_count + 2].text
    )
    package.loaded["ava-review.session"] = nil
end

local function test_pr_id_aliases_open_valid_prs_and_reject_invalid_numbers(ava_review, messages)
    local opened = {}
    package.loaded["ava-review.session"] = {
        open = function(number, repo)
            opened = { number = number, repo = repo }
        end,
    }
    ava_review.command({ "123" })
    assert(opened.number == 123 and opened.repo == nil, ":AvaReview 123 aliases :AvaReview open 123: " .. vim.inspect(opened))
    opened = {}
    ava_review.command({ "#456" })
    assert(opened.number == 456 and opened.repo == nil, ":AvaReview #456 aliases :AvaReview open #456: " .. vim.inspect(opened))
    opened = {}
    ava_review.command({ "https://github.com/octo/gadgets/pull/78" })
    assert(opened.number == 78 and opened.repo == "octo/gadgets", ":AvaReview <url> aliases :AvaReview open <url>: " .. vim.inspect(opened))

    local before_invalid_pr_id = #messages
    ava_review.command({ "0" })
    assert(#messages == before_invalid_pr_id + 1 and messages[#messages].level == vim.log.levels.ERROR, ":AvaReview 0 emits ERROR")
    assert(messages[#messages].text:find("invalid pull request", 1, true) ~= nil, messages[#messages].text)
    ava_review.command({ "-7" })
    assert(messages[#messages].level == vim.log.levels.ERROR, ":AvaReview -7 emits ERROR")
    assert(messages[#messages].text:find("invalid pull request", 1, true) ~= nil, messages[#messages].text)
    ava_review.command({ "3.14" })
    assert(messages[#messages].level == vim.log.levels.ERROR, ":AvaReview 3.14 emits ERROR")
    assert(messages[#messages].text:find("invalid pull request", 1, true) ~= nil, messages[#messages].text)
    ava_review.command({ "123", "extra" })
    assert(messages[#messages].level == vim.log.levels.ERROR, ":AvaReview 123 extra emits ERROR")
    assert(messages[#messages].text:find("too many arguments", 1, true) ~= nil, messages[#messages].text)
    package.loaded["ava-review.session"] = nil
end

local function create_recording_session_stub(calls)
    local function record(method_name)
        return function()
            calls[#calls + 1] = { method_name = method_name }
        end
    end
    return {
        toggle_view = record("toggle_view"),
        comment_current = function(options)
            calls[#calls + 1] = { method_name = "comment_current", options = options }
        end,
        toggle_comment_mode_current = record("toggle_comment_mode_current"),
        set_comment_mode_current = function(mode)
            calls[#calls + 1] = { method_name = "set_comment_mode_current", mode = mode }
        end,
        suggest_current = record("suggest_current"),
        expand_current = record("expand_current"),
        summary_current = record("summary_current"),
        conversation_current = record("conversation_current"),
        submit_current = record("submit_current"),
        push_current = record("push_current"),
        popup_current = record("popup_current"),
        jump_thread_current = function(step)
            calls[#calls + 1] = { method_name = "jump_thread_current", step = step }
        end,
        reset_layout_current = record("reset_layout_current"),
        agent_current = function(provider, selection)
            calls[#calls + 1] = { method_name = "agent_current", provider = provider, selection = selection }
        end,
    }
end

local function test_subcommands_and_plug_actions_invoke_expected_session_methods(ava_review, calls)
    for _, subcommand in ipairs({ "toggle", "reset-layout", "suggest", "expand", "summary", "conversation", "submit", "push" }) do
        ava_review.command({ subcommand })
    end
    vim.cmd("1,2AvaReview comment")
    for _, action_name in ipairs({ "comment", "suggest_comment", "file_comment", "thread_popup", "next_thread", "prev_thread", "reset_layout", "comment_mode" }) do
        ava_review.action(action_name)
    end
    ava_review.command({ "comment-mode" })
    ava_review.command({ "comment-mode", "local" })
    ava_review.command({ "comment-mode", "github" })

    local expected_methods = {
        "toggle_view", "reset_layout_current", "suggest_current", "expand_current",
        "summary_current", "conversation_current", "submit_current", "push_current",
    }
    for index, method_name in ipairs(expected_methods) do
        assert(calls[index].method_name == method_name, method_name)
    end
    assert(calls[9].method_name == "comment_current" and calls[9].options.line1 == 1 and calls[9].options.line2 == 2 and calls[9].options.range == 2)
    assert(calls[10].method_name == "comment_current" and not calls[10].options.suggest and not calls[10].options.file)
    assert(calls[11].method_name == "comment_current" and calls[11].options.suggest == true)
    assert(calls[12].method_name == "comment_current" and calls[12].options.file == true)
    assert(calls[13].method_name == "popup_current")
    assert(calls[14].method_name == "jump_thread_current" and calls[14].step == 1)
    assert(calls[15].method_name == "jump_thread_current" and calls[15].step == -1)
    assert(calls[16].method_name == "reset_layout_current")
    assert(calls[17].method_name == "toggle_comment_mode_current")
    assert(calls[18].method_name == "toggle_comment_mode_current")
    assert(calls[19].method_name == "set_comment_mode_current" and calls[19].mode == "local")
    assert(calls[20].method_name == "set_comment_mode_current" and calls[20].mode == "github")
end

local function test_normal_and_visual_comment_keymaps_forward_expected_ranges(ava_review, calls, range_buffer)
    ava_review.bind_buffer_keys(range_buffer)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_feedkeys("gc", "xt", false)
    local normal_comment = calls[#calls]
    assert(
        normal_comment.method_name == "comment_current" and normal_comment.options.line1 == nil and not normal_comment.options.suggest and vim.fn.mode(1) == "n",
        "normal gc: " .. vim.inspect(normal_comment)
    )

    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_feedkeys("gC", "xt", false)
    local normal_suggest = calls[#calls]
    assert(
        normal_suggest.method_name == "comment_current" and normal_suggest.options.line1 == nil and normal_suggest.options.suggest == true and vim.fn.mode(1) == "n",
        "normal gC: " .. vim.inspect(normal_suggest)
    )

    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_feedkeys("Vjjgc", "xt", false)
    local visual_comment = calls[#calls]
    assert(
        visual_comment.method_name == "comment_current" and visual_comment.options.line1 == 1 and visual_comment.options.line2 == 3 and visual_comment.options.range == 2 and not visual_comment.options.suggest and vim.fn.mode(1) == "n",
        "visual Vjjgc: " .. vim.inspect(visual_comment) .. " mode=" .. vim.fn.mode(1)
    )

    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.api.nvim_feedkeys("VjjgC", "xt", false)
    local visual_suggest = calls[#calls]
    assert(
        visual_suggest.method_name == "comment_current" and visual_suggest.options.line1 == 2 and visual_suggest.options.line2 == 4 and visual_suggest.options.range == 2 and visual_suggest.options.suggest == true and vim.fn.mode(1) == "n",
        "visual VjjgC: " .. vim.inspect(visual_suggest) .. " mode=" .. vim.fn.mode(1)
    )
end

local function test_reverse_visual_and_ranged_ex_commands_dispatch_expected_options(calls)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    vim.api.nvim_feedkeys("Vkk", "xt", false)
    vim.api.nvim_feedkeys("gc", "xt", false)
    local reverse_visual = calls[#calls]
    assert(
        reverse_visual.method_name == "comment_current" and reverse_visual.options.line1 == 2 and reverse_visual.options.line2 == 4 and reverse_visual.options.range == 2 and not reverse_visual.options.suggest and vim.fn.mode(1) == "n",
        "reverse visual Vkk gc: " .. vim.inspect(reverse_visual) .. " mode=" .. vim.fn.mode(1)
    )

    vim.cmd("1,2AvaReview comment line")
    local ranged_line = calls[#calls]
    assert(
        ranged_line.method_name == "comment_current" and ranged_line.options.line1 == 1 and ranged_line.options.line2 == 2 and ranged_line.options.range == 2 and not ranged_line.options.suggest and not ranged_line.options.file,
        "1,2AvaReview comment line preserves range: " .. vim.inspect(ranged_line)
    )

    vim.cmd("1,2AvaReview comment suggest")
    local ranged_suggest = calls[#calls]
    assert(
        ranged_suggest.method_name == "comment_current" and ranged_suggest.options.line1 == 1 and ranged_suggest.options.line2 == 2 and ranged_suggest.options.range == 2 and ranged_suggest.options.suggest == true,
        "1,2AvaReview comment suggest preserves range: " .. vim.inspect(ranged_suggest)
    )

    vim.cmd("2,3AvaRev comment line")
    local alias_ranged = calls[#calls]
    assert(
        alias_ranged.method_name == "comment_current" and alias_ranged.options.line1 == 2 and alias_ranged.options.line2 == 3 and alias_ranged.options.range == 2 and not alias_ranged.options.suggest and not alias_ranged.options.file,
        "2,3AvaRev comment line dispatches via alias and preserves range: " .. vim.inspect(alias_ranged)
    )

    vim.cmd("AvaRev toggle")
    assert(calls[#calls].method_name == "toggle_view", ":AvaRev toggle dispatches non-ranged subcommand")

    local wizard = require("ava-review.tui.wizard")
    vim.cmd("AvaRev")
    assert(wizard.is_open() == true, "bare :AvaRev Ex command opens the Command Palette")
    wizard.close()
end

local function test_global_leader_a_forwards_normal_and_visual_selections(calls)
    local plain_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, plain_buffer)
    vim.api.nvim_buf_set_lines(plain_buffer, 0, -1, false, { "alpha", "beta", "gamma", "delta", "epsilon" })

    local leader_a = vim.api.nvim_replace_termcodes("<leader>A", true, false, true)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_feedkeys(leader_a, "xt", false)
    local normal_agent = calls[#calls]
    assert(
        normal_agent.method_name == "agent_current" and normal_agent.provider == nil and normal_agent.selection == nil and vim.fn.mode(1) == "n",
        "normal global <leader>A toggles agent: " .. vim.inspect(normal_agent)
    )

    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_feedkeys("Vjj" .. leader_a, "xt", false)
    local visual_agent = calls[#calls]
    assert(
        visual_agent.method_name == "agent_current"
            and visual_agent.provider == nil
            and visual_agent.selection ~= nil
            and visual_agent.selection.line1 == 1
            and visual_agent.selection.line2 == 3
            and vim.fn.mode(1) == "n",
        "visual global Vjj<leader>A forwards selection and exits visual mode: " .. vim.inspect(visual_agent)
    )

    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    vim.api.nvim_feedkeys("Vkk", "xt", false)
    vim.api.nvim_feedkeys(leader_a, "xt", false)
    local reverse_agent = calls[#calls]
    assert(
        reverse_agent.method_name == "agent_current"
            and reverse_agent.selection ~= nil
            and reverse_agent.selection.line1 == 2
            and reverse_agent.selection.line2 == 4
            and vim.fn.mode(1) == "n",
        "reverse visual global Vkk<leader>A sorts selection: " .. vim.inspect(reverse_agent)
    )
    vim.api.nvim_buf_delete(plain_buffer, { force = true })
end

local function test_ranged_ava_review_agent_forwards_line_selection_and_provider(calls)
    local plain_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, plain_buffer)
    vim.api.nvim_buf_set_lines(plain_buffer, 0, -1, false, { "alpha", "beta", "gamma", "delta", "epsilon" })

    vim.cmd("1,3AvaReview agent")
    local ranged_agent = calls[#calls]
    assert(
        ranged_agent.method_name == "agent_current"
            and ranged_agent.provider == nil
            and ranged_agent.selection ~= nil
            and ranged_agent.selection.line1 == 1
            and ranged_agent.selection.line2 == 3,
        "1,3AvaReview agent forwards range selection: " .. vim.inspect(ranged_agent)
    )

    vim.cmd("1,3AvaReview agent codex")
    local ranged_codex = calls[#calls]
    assert(
        ranged_codex.method_name == "agent_current"
            and ranged_codex.provider == "codex"
            and ranged_codex.selection ~= nil
            and ranged_codex.selection.line1 == 1
            and ranged_codex.selection.line2 == 3,
        "1,3AvaReview agent codex forwards provider and range selection: " .. vim.inspect(ranged_codex)
    )
    vim.api.nvim_buf_delete(plain_buffer, { force = true })
end

local function test_invalid_subcommand_arguments_emit_error_notifications(ava_review, messages)
    local error_cases = {
        { args = { "toggle", "split", "extra" }, expected = "too many arguments", label = "extra arg on toggle errors" },
        { args = { "sync", "unexpected" }, expected = "does not accept arguments", label = "arg on sync errors" },
        { args = { "reset-layout", "extra" }, expected = "does not accept arguments", label = "arg on reset-layout errors" },
        { args = { "comment-mode", "invalid" }, expected = "invalid comment mode", label = "invalid arg on comment-mode errors" },
        { args = { "comment-mode", "local", "extra" }, expected = "too many arguments", label = "extra arg on comment-mode errors" },
    }
    for _, case in ipairs(error_cases) do
        local message_count_before = #messages
        ava_review.command(case.args)
        assert(#messages == message_count_before + 1 and messages[#messages].level == vim.log.levels.ERROR, case.label)
        assert(messages[#messages].text:find(case.expected, 1, true) ~= nil, messages[#messages].text)
    end
end

return function()
    local ava_review = require("ava-review")
    local messages = {}
    require("ava-review.notify").set_listener(function(_, message, level)
        messages[#messages + 1] = { text = "ava-review: " .. message, level = level }
    end)

    test_unknown_and_invalid_subcommands_emit_errors_and_warn_notifies(ava_review, messages)
    test_open_and_review_subcommands_open_pr_and_reject_invalid_args(ava_review, messages)
    test_pr_id_aliases_open_valid_prs_and_reject_invalid_numbers(ava_review, messages)

    local calls = {}
    package.loaded["ava-review.session"] = create_recording_session_stub(calls)
    local range_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, range_buffer)
    vim.api.nvim_buf_set_lines(range_buffer, 0, -1, false, { "one", "two", "three", "four", "five" })

    test_subcommands_and_plug_actions_invoke_expected_session_methods(ava_review, calls)
    test_normal_and_visual_comment_keymaps_forward_expected_ranges(ava_review, calls, range_buffer)
    test_reverse_visual_and_ranged_ex_commands_dispatch_expected_options(calls)
    test_global_leader_a_forwards_normal_and_visual_selections(calls)
    test_ranged_ava_review_agent_forwards_line_selection_and_provider(calls)
    test_invalid_subcommand_arguments_emit_error_notifications(ava_review, messages)

    vim.api.nvim_buf_delete(range_buffer, { force = true })
    package.loaded["ava-review.session"] = nil
end
