-- Declarative schema for `:AvaReview` subcommands, driving the floating
-- command palette, interactive steppers, and subcommand argument completion.
-- Command aliases live in `COMMAND_ALIASES` and are not palette entries.
local comment_spec = require("ava-review.commands.schema.comment")
local companion_spec = require("ava-review.commands.schema.companion")
local open_spec = require("ava-review.commands.schema.open")
local predicates = require("ava-review.commands.schema.predicates")

local M = {}

--- Alternate `:AvaReview` names that dispatch as an existing command.
--- Add a row to accept another typed name without a palette entry or a
--- completion candidate. Keys are the alias; values are canonical command ids.
local COMMAND_ALIASES = {
    full = "stream",
    review = "open",
    self = "local",
}

local function ava_review()
    return require("ava-review")
end

local function session_module()
    return require("ava-review.session")
end

--- Extracts the `YYYY-MM-DD` date prefix from an ISO-8601 `iso_timestamp`,
--- returning `"unknown"` when the timestamp is missing or unparseable.
--- @param iso_timestamp string|nil
--- @return string
M.format_pr_updated_date = open_spec.format_pr_updated_date

local function create_toggle_command_spec()
    return {
        id = "toggle",
        label = "Switch Diff View",
        help = "Choose between unified inline diffs and side-by-side split diffs for review buffers.",
        requires_session = true,
        steps = {
            {
                id = "mode",
                label = "Diff View Layout",
                help = "Pick the diff layout to use for review buffers.",
                kind = "select",
                default = function()
                    return require("ava-review.view_mode").get() == "split" and "unified" or "split"
                end,
                options = {
                    { value = "unified", label = "Unified Diff", badge = "[unified]", help = "Display additions and removals inline within a single diff pane." },
                    { value = "split", label = "Side-by-Side Split", badge = "[split]", help = "Display the base and head versions side by side in two panes." },
                },
            },
        },
        execute = function(answers)
            session_module().set_view_mode(answers.mode)
        end,
    }
end

local function create_agent_command_spec()
    return {
        id = "agent",
        label = "Coding Agent Panel",
        help = "Open, configure, or hide the interactive coding-agent terminal split in a review or standalone tab.",
        requires_session = false,
        when = predicates.is_agent_executable,
        steps = {
            {
                id = "provider",
                label = "Coding Agent Provider",
                help = "Choose which coding agent CLI to launch in the terminal split.",
                kind = "select",
                when = function(_answers, context)
                    return not (context and (context.is_agent_open or context.has_live_agent))
                end,
                default = function()
                    return ava_review().config.agent or "claude"
                end,
                options = {
                    { value = "claude", label = "Claude Code", badge = "[claude]", help = "Launch Claude Code in the current tab's terminal split." },
                    { value = "codex", label = "Codex", badge = "[codex]", help = "Launch Codex in the current tab's terminal split." },
                },
            },
        },
        execute = function(answers)
            session_module().agent_current(answers.provider)
        end,
    }
end

local function create_session_action_spec(id, label, help, session_method, when_predicate)
    return {
        id = id,
        label = label,
        help = help,
        requires_session = true,
        when = when_predicate,
        execute = function()
            session_module()[session_method]()
        end,
    }
end

local function create_close_command_spec()
    return {
        id = "close",
        label = "Close Review Session",
        help = "Close the current tab's pull request review session and stop its background engine.",
        requires_session = false,
        when = predicates.is_close_executable,
        execute = function()
            session_module().close_current()
        end,
    }
end

local function create_keys_command_spec()
    return {
        id = "keys",
        label = "Keyboard Shortcuts",
        help = "Show all keyboard shortcuts for navigating reviews, comments, panels, and menus.",
        requires_session = false,
        execute = function()
            require("ava-review.views.cheatsheet").open()
        end,
    }
end

local function validate_local_base_ref(value)
    local trimmed = vim.trim(tostring(value or ""))
    if trimmed == "" then
        return false, "Enter a git ref such as develop, main, or HEAD."
    end
    if trimmed:sub(1, 1) == "-" or trimmed:find("%s") ~= nil or trimmed:find("%c") ~= nil then
        return false, "Base git ref cannot start with '-' or contain whitespace."
    end
    return true
end

local function create_local_command_spec()
    return {
        id = "local",
        arg_completions = { ".", "working", "staged" },
        label = "Review Current Worktree",
        help = "Review the current worktree against its base branch (auto-attaches if an open PR exists).",
        requires_session = false,
        requires_git_repo = true,
        steps = {
            {
                id = "comparison_mode",
                label = "Comparison",
                help = "Choose which Git changes to show in this review.",
                kind = "select",
                default = "auto",
                options = {
                    { value = "auto", label = "Auto-detect", badge = "[auto]", help = "Use the default base or attach to the open pull request." },
                    { value = "base", label = "Base ref", badge = "[base]", help = "Diff against an explicit branch or commit." },
                    { value = "dot", label = "Uncommitted vs HEAD", badge = "[.]", help = "Review staged, unstaged, and untracked changes against HEAD." },
                    { value = "working", label = "Unstaged vs index", badge = "[working]", help = "Review unstaged and untracked changes against the index." },
                    { value = "staged", label = "Staged vs HEAD", badge = "[staged]", help = "Review staged changes in read-only index buffers." },
                },
            },
            {
                id = "base",
                label = "Base Git Ref",
                help = "Enter the git ref to diff the current worktree against (for example develop, main, or HEAD).",
                kind = "text",
                default = function() return require("ava-review.session.open_local").default_comparison() end,
                when = function(answers) return answers.comparison_mode == "base" end,
                validate = validate_local_base_ref,
            },
        },
        execute = function(answers, context)
            if type(context) == "table" and context.is_git_repo == false then
                return ava_review().error("Review Current Worktree requires a local git checkout")
            end
            local scopes = { dot = ".", working = "working", staged = "staged" }
            local label = scopes[answers.comparison_mode]
            if answers.comparison_mode == "base" then
                label = vim.trim(tostring(answers.base or ""))
            end
            return session_module().open_local(label, answers.comparison_mode == "base")
        end,
    }
end

--- Builds the ordered list of declarative specs for `:AvaReview` subcommands.
--- @return table[]
function M.create_command_specs()
    local specs = {
        open_spec.create_open_command_spec(),
        create_local_command_spec(),
        create_session_action_spec("sync", "Sync with GitHub", "Sync with GitHub (or detect and link an open PR when reviewing locally).", "sync_current", predicates.is_live_session),
        create_toggle_command_spec(),
        create_session_action_spec("panel", "Toggle Diff Sidebar", "Show or hide the pull request file-tree sidebar in the current review tab.", "panel_current"),
        create_session_action_spec("reset-layout", "Reset Layout", "Reset sidebar and agent panel sizes for the visible layout and equalize editor splits.", "reset_layout_current"),
        create_session_action_spec("stream", "Full Branch Diff", "Return to the full branch diff view showing all changed files in a continuous scroll.", "stream_current", predicates.is_stream_executable),
        comment_spec.create_comment_command_spec(),
        comment_spec.create_comment_mode_command_spec(),
        create_session_action_spec("suggest", "Suggest Code Change", "Draft a review comment pre-filled with a GitHub suggestion block for the current line.", "suggest_current", predicates.is_suggest_executable),
        create_session_action_spec("expand", "Expand Inline Threads", "Toggle inline expansion of review threads across diff and stream buffers.", "expand_current"),
        create_session_action_spec("summary", "Open Diff Summary", "View the pull request description and diff stats above the conversation in the main review window.", "summary_current", predicates.is_conversation_executable),
        create_session_action_spec("conversation", "Open PR Conversation", "Read and post top-level pull request issue comments in the main review window.", "conversation_current", predicates.is_conversation_executable),
    }
    vim.list_extend(specs, companion_spec.create_specs())
    return vim.list_extend(specs, {
        create_session_action_spec("pr-comment", "Add PR Comment", "Post a standalone pull request conversation comment, separate from the pending review.", "pr_comment_current", predicates.is_live_session),
        create_session_action_spec("submit", "Submit Review", "Preview pending draft comments and submit your review decision to GitHub.", "submit_current", predicates.is_live_linked_pr_session),
        create_session_action_spec("push", "Push Head Branch", "Push local commits on the checked-out pull request branch back to GitHub.", "push_current", predicates.is_live_linked_pr_session),
        create_agent_command_spec(),
        create_session_action_spec("send", "Send Local Threads to Agent", "Prompt the coding agent to address pending local review threads in this worktree.", "send_current", predicates.is_send_executable),
        create_session_action_spec("prepass", "Run Agent Pre-Pass", "Ask the coding agent to scan the pull request diff and post local pre-pass findings.", "prepass_current", predicates.is_live_session),
        create_session_action_spec("prep", "Prepare Review Guide", "Ask the coding agent to write the guide, summary, test plan, and explainers for this review.", "prep_current", predicates.is_prep_executable),
        create_session_action_spec("retarget", "Retarget Review to Current Branch", "Move this paused review to the branch and comparison the worktree now shows.", "retarget_current", predicates.is_retarget_executable),
        create_close_command_spec(),
        create_keys_command_spec(),
    })
end

--- Finds the declarative command spec matching `id`, or `nil` if unknown.
--- @param id string
--- @return table|nil
function M.find_command_spec(id)
    for _, command in ipairs(M.create_command_specs()) do
        if command.id == id then
            return command
        end
    end
    return nil
end

--- Returns configured aliases sorted by alias name.
--- Each entry is `{ alias = string, command_id = string }`.
--- @return table[]
function M.list_command_aliases()
    local aliases = {}
    for alias, command_id in pairs(COMMAND_ALIASES) do
        aliases[#aliases + 1] = { alias = alias, command_id = command_id }
    end
    table.sort(aliases, function(left, right)
        return left.alias < right.alias
    end)
    return aliases
end

--- Maps `name` to its canonical command id.
--- A known command id maps to itself. An alias maps to its target.
--- An unknown name returns nil.
--- @param name string|nil
--- @return string|nil
function M.canonicalize_command_id(name)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    local alias_target = COMMAND_ALIASES[name]
    if type(alias_target) == "string" then
        return alias_target
    end
    if M.find_command_spec(name) ~= nil then
        return name
    end
    return nil
end

--- Checks that every alias names a real command and does not reuse a command id.
--- @return boolean, string|nil
function M.validate_command_aliases()
    local command_ids = {}
    for _, command_id in ipairs(M.list_command_ids()) do
        command_ids[command_id] = true
    end
    for _, entry in ipairs(M.list_command_aliases()) do
        if command_ids[entry.alias] then
            return false, ("alias %q collides with a command id"):format(entry.alias)
        end
        if not command_ids[entry.command_id] then
            return false, ("alias %q targets unknown command %q"):format(entry.alias, tostring(entry.command_id))
        end
    end
    return true
end

--- Returns the ordered list of all 23 `:AvaReview` subcommand IDs.
--- @return string[]
function M.list_command_ids()
    local ids = {}
    for _, command in ipairs(M.create_command_specs()) do
        ids[#ids + 1] = command.id
    end
    return ids
end

--- Returns valid direct argument completions for `subcommand`, derived from its
--- single-step select options in the schema (or `{}` when none apply).
--- @param subcommand string|nil
--- @return string[]
function M.subcommand_arg_completions(subcommand)
    local resolved_id = M.canonicalize_command_id(subcommand) or subcommand
    local command = M.find_command_spec(resolved_id)
    if command and command.arg_completions then
        return vim.deepcopy(command.arg_completions)
    end
    if not command or type(command.steps) ~= "table" or #command.steps ~= 1 then
        return {}
    end
    local step = command.steps[1]
    if step.kind ~= "select" or type(step.options) ~= "table" then
        return {}
    end
    local values = {}
    for _, option in ipairs(step.options) do
        if type(option.value) == "string" then
            values[#values + 1] = option.value
        end
    end
    return values
end

return M
