-- Declarative schema specs for `:AvaReview comment` and `:AvaReview comment-mode`,
-- driving the Command Palette, interactive steppers, and argument completion.
local predicates = require("ava-review.commands.schema.predicates")

local M = {}

local function session_module()
    return require("ava-review.session")
end

local function create_comment_options_with_extra(command_options, extra)
    local merged = {}
    if type(command_options) == "table" then
        merged.line1 = command_options.line1
        merged.line2 = command_options.line2
        merged.range = command_options.range
    end
    for key, value in pairs(extra or {}) do
        merged[key] = value
    end
    return merged
end

local function execute_comment_command(answers, context)
    local command_options = context and context.cmd_opts or nil
    if answers.kind == "file" then
        return session_module().comment_current({ file = true })
    end
    if answers.kind == "suggest" then
        return session_module().comment_current(create_comment_options_with_extra(command_options, { suggest = true }))
    end
    return session_module().comment_current(command_options)
end

local function create_comment_scope_options()
    return {
        {
            value = "line",
            label = "Line / Selection Comment",
            badge = "[line]",
            help = "Attach a review comment to the current diff line or visual selection.",
            when = predicates.is_on_diff_line_option,
        },
        {
            value = "file",
            label = "File-Level Comment",
            badge = "[file]",
            help = "Attach a review comment to the current file without anchoring to a line.",
            when = predicates.can_comment_file_option,
        },
        {
            value = "suggest",
            label = "Code Suggestion",
            badge = "[suggest]",
            help = "Draft a review comment pre-filled with a GitHub code suggestion block.",
            when = predicates.is_on_diff_line_option,
        },
    }
end

--- Builds the declarative `:AvaReview comment` command spec for the Command Palette
--- and direct-argument completion, gating scope options by cursor location.
--- Called by `create_command_specs` in `ava-review.commands.schema`.
--- @return table
function M.create_comment_command_spec()
    return {
        id = "comment",
        label = "Add Review Comment",
        help = "Draft a new review comment on the current line, visual selection, or entire file.",
        requires_session = true,
        when = predicates.is_comment_executable,
        steps = {
            {
                id = "kind",
                label = "Comment Scope",
                help = "Choose whether to comment on the current line, the whole file, or suggest code.",
                kind = "select",
                default = function(_answers, context)
                    return (context and context.is_on_diff_line) and "line" or "file"
                end,
                options = create_comment_scope_options(),
            },
        },
        execute = execute_comment_command,
    }
end

--- Builds the declarative `:AvaReview comment-mode` command spec for switching the
--- session's default comment destination between GitHub and local agent threads,
--- preselecting the opposite of the active mode in the interactive stepper.
--- Called by `create_command_specs` in `ava-review.commands.schema`.
--- @return table
function M.create_comment_mode_command_spec()
    return {
        id = "comment-mode",
        label = "Switch Comment Mode",
        help = "Choose whether new comments default to GitHub review drafts or local agent threads.",
        requires_session = true,
        when = predicates.is_live_linked_pr_session,
        steps = {
            {
                id = "mode",
                label = "Default Comment Mode",
                help = "Pick whether new review comments default to GitHub or local agent threads.",
                kind = "select",
                default = function(_answers, context)
                    return (context and context.comment_mode == "local") and "github" or "local"
                end,
                options = {
                    { value = "github", label = "GitHub Comments", badge = "[github]", help = "Open new comment boxes targeting GitHub review drafts or PR comments." },
                    { value = "local", label = "Local Agent Comments", badge = "[local]", help = "Open new comment boxes targeting local-only threads for the coding agent." },
                },
            },
        },
        execute = function(answers)
            session_module().set_comment_mode_current(answers.mode)
        end,
    }
end

return M
