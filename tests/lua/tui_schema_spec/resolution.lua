local schema = require("ava-review.tui.schema")

local function extract_ids(items)
    local ids = {}
    for _, item in ipairs(items) do
        ids[#ids + 1] = item.id
    end
    return ids
end

local function create_branch_command()
    return {
        id = "branch_demo",
        label = "Branch Demo",
        help = "Exercises discriminant resolution.",
        steps = {
            { id = "mode", label = "Mode", help = "Pick mode.", kind = "text" },
            {
                id = "custom_kind", label = "Custom Kind", help = "Pick custom kind.", kind = "text",
                when = function(answers) return answers.mode == "custom" end,
            },
            {
                id = "custom_detail", label = "Custom Detail", help = "Provide custom detail.", kind = "text",
                when = function(answers) return answers.custom_kind == "advanced" end,
            },
            {
                id = "session_note", label = "Session Note", help = "Note for active session.", kind = "text",
                when = function(_answers, context) return context.has_session == true end,
            },
        },
    }
end

local function test_active_steps_and_defaults(branch_command)
    assert(
        vim.deep_equal(extract_ids(schema.get_active_steps_from_command(branch_command, {}, {})), { "mode" }),
        "only unconditional step active initially"
    )
    assert(
        vim.deep_equal(
            extract_ids(schema.get_active_steps_from_command(branch_command, { mode = "custom" }, { has_session = true })),
            { "mode", "custom_kind", "session_note" }
        ),
        "discriminant and context predicates include matching steps"
    )
    assert(
        vim.deep_equal(
            extract_ids(
                schema.get_active_steps_from_command(
                    branch_command,
                    { mode = "custom", custom_kind = "advanced" },
                    { has_session = false }
                )
            ),
            { "mode", "custom_kind", "custom_detail" }
        ),
        "chained discriminants resolve in order"
    )

    assert(schema.get_default_value_from_step({ default = "list" }, {}, {}) == "list", "static string default")
    assert(schema.get_default_value_from_step({ default = false }, {}, {}) == false, "static boolean false default")
    assert(schema.get_default_value_from_step({}, {}, {}) == nil, "missing default returns nil")
    assert(
        schema.get_default_value_from_step({
            default = function(answers, context)
                return (answers.mode or "none") .. ":" .. (context.default_agent or "claude")
            end,
        }, { mode = "auto" }, { default_agent = "codex" }) == "auto:codex",
        "function default receives answers and context"
    )
end

local function test_pruning_and_toggle_options(branch_command, valid_commands)
    local original_answers = {
        mode = "auto",
        custom_kind = "advanced",
        custom_detail = "secret-value",
        unrelated_stale = "drop-me",
    }
    local snapshot_before = vim.deepcopy(original_answers)
    local pruned = schema.prune_inactive_answers(branch_command, original_answers, { has_session = false })
    assert(vim.deep_equal(pruned, { mode = "auto" }), "transitive inactive answers pruned: " .. vim.inspect(pruned))
    assert(vim.deep_equal(original_answers, snapshot_before), "input answers table is never mutated")

    local boolean_pruned = schema.prune_inactive_answers(
        valid_commands[1],
        { source = "list", open_drafts = false, manual_pr = "#99" },
        {}
    )
    assert(
        vim.deep_equal(boolean_pruned, { source = "list", open_drafts = false }),
        "active false boolean answer preserved while inactive manual_pr pruned: " .. vim.inspect(boolean_pruned)
    )

    local toggle_options = schema.create_toggle_options_from_step({
        no_label = "No (default)",
        no_help = "Keep drafts hidden.",
        yes_label = "Yes",
        yes_help = "Include draft pull requests.",
    })
    assert(
        vim.deep_equal(toggle_options, {
            { value = false, label = "No (default)", help = "Keep drafts hidden." },
            { value = true, label = "Yes", help = "Include draft pull requests." },
        }),
        "toggle options match expected structure: " .. vim.inspect(toggle_options)
    )
end

local function create_gated_commands()
    return {
        { id = "open", label = "Open", help = "Open PR.", requires_session = false },
        { id = "local", label = "Local", help = "Local review.", requires_session = false, requires_git_repo = true },
        { id = "sync", label = "Sync", help = "Sync PR.", requires_session = true },
        {
            id = "stream", label = "Full Branch Diff", help = "Return to full diff.", requires_session = true,
            when = function(context) return not (context and context.is_stream_visible == true) end,
        },
        {
            id = "submit", label = "Submit", help = "Submit PR review.", requires_session = true,
            when = function(context) return context.is_linked_pr == true and not context.is_read_only end,
        },
    }
end

local function test_command_executability_and_select_option_filtering()
    local gated_commands = create_gated_commands()
    assert(schema.is_command_executable(gated_commands[1], {}) == true, "unconditional command is executable")
    assert(schema.is_command_executable(gated_commands[2], { is_git_repo = false }) == false, "requires_git_repo fails")
    assert(schema.is_command_executable(gated_commands[2], {}) == true, "requires_git_repo defaults true")
    assert(schema.is_command_executable(gated_commands[3], { has_session = false }) == false, "requires_session fails")
    assert(schema.is_command_executable(gated_commands[4], { has_session = true, is_stream_visible = true }) == false, "hides stream")
    assert(schema.is_command_executable(gated_commands[4], { has_session = true, is_stream_visible = false }) == true, "shows stream")
    assert(schema.is_command_executable(gated_commands[5], { has_session = true, is_linked_pr = false }) == false, "filters unlinked")
    assert(schema.is_command_executable(gated_commands[5], { has_session = true, is_linked_pr = true, is_read_only = true }) == false, "filters read-only")
    assert(schema.is_command_executable(gated_commands[5], { has_session = true, is_linked_pr = true }) == true, "allows matching context")

    assert(vim.deep_equal(extract_ids(schema.get_active_commands(gated_commands, { has_session = false, is_git_repo = false })), { "open" }))
    assert(vim.deep_equal(extract_ids(schema.get_active_commands(gated_commands, { has_session = false, is_git_repo = true })), { "open", "local" }))
    assert(vim.deep_equal(
        extract_ids(schema.get_active_commands(gated_commands, { has_session = true, is_git_repo = true, is_linked_pr = false, is_stream_visible = true })),
        { "open", "local", "sync" }
    ))
    assert(vim.deep_equal(
        extract_ids(schema.get_active_commands(gated_commands, { has_session = true, is_git_repo = true, is_linked_pr = true, is_stream_visible = false })),
        { "open", "local", "sync", "stream", "submit" }
    ))

    local gated_step = {
        id = "kind", label = "Comment Scope", help = "Choose comment scope.", kind = "select",
        options = {
            { value = "line", label = "Line", when = function(_answers, command_context) return command_context.is_on_diff_line == true end },
            { value = "file", label = "File", when = function(_answers, command_context) return command_context.can_comment_file == true end },
            { value = "always", label = "Always" },
        },
    }
    local file_only_options = schema.get_active_options_from_step(gated_step, {}, { is_on_diff_line = false, can_comment_file = true })
    assert(#file_only_options == 2 and file_only_options[1].value == "file" and file_only_options[2].value == "always", "filters select options")
    assert(#gated_step.options == 3, "step.options is not mutated")
end

return function(valid_commands)
    local branch_command = create_branch_command()
    test_active_steps_and_defaults(branch_command)
    test_pruning_and_toggle_options(branch_command, valid_commands)
    test_command_executability_and_select_option_filtering()
end
