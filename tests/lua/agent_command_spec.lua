-- Specs for pure agent command parsing, cold-start argv, and Claude Vim-mode detection.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local ava_review = require("ava-review")
local command = require("ava-review.agent.command")

local EXPECTED_CODEX_QUEUE_ARGS = {
    "-c",
    'tui.keymap.composer.queue=["enter","tab"]',
    "-c",
    'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]',
}

local function create_expected_codex_argv(prefix, resume_session_id)
    local expected = {}
    for _, token in ipairs(prefix) do
        expected[#expected + 1] = token
    end
    for _, token in ipairs(EXPECTED_CODEX_QUEUE_ARGS) do
        expected[#expected + 1] = token
    end
    if resume_session_id then
        expected[#expected + 1] = "resume"
        expected[#expected + 1] = resume_session_id
    end
    return expected
end

local function test_parse_command_argv_splits_quoted_tokens_preserves_tables_and_uses_fallback_when_blank()
    assert(vim.deep_equal(command.parse_command_argv("cl", "claude"), { "cl" }), "plain executable string")
    assert(vim.deep_equal(command.parse_command_argv("cl --model opus", "claude"), { "cl", "--model", "opus" }), "string with flags")
    assert(
        vim.deep_equal(command.parse_command_argv("cl --tag 'a b' \"c d\"", "claude"), { "cl", "--tag", "a b", "c d" }),
        "single and double quoted tokens"
    )
    assert(vim.deep_equal(command.parse_command_argv({ "cl", "--fast" }, "claude"), { "cl", "--fast" }), "argv table preserved")
    assert(vim.deep_equal(command.parse_command_argv("", "claude"), { "claude" }), "empty string uses fallback")
    assert(vim.deep_equal(command.parse_command_argv("   \t ", "claude"), { "claude" }), "whitespace uses fallback")
    assert(vim.deep_equal(command.parse_command_argv(nil, "codex"), { "codex" }), "nil uses fallback")
end

local function test_claude_launch_argv_uses_session_id_and_resume_with_prompt()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000001"
    assert(command.build_claude_project_slug_from_worktree(worktree) == "-tmp-my-repo-work-pr-7", "slug built")
    assert(not command.has_claude_transcript(worktree, session_id, home_directory), "transcript missing initially")

    local config = { agent = "claude", claude_cmd = "cl --model opus", codex_cmd = "codex" }
    local fresh_no_prompt = command.create_launch_argv_from_plan(
        config, worktree, { kind = "claude", sessionId = session_id, isResume = false }, home_directory
    )
    assert(vim.deep_equal(fresh_no_prompt, { "cl", "--model", "opus", "--session-id", session_id }), "fresh claude without prompt")

    local tricky_prompt = "- fix item\nCheck $HOME and 'quotes' and \"double\""
    assert(command.can_use_cli_initial_prompt("claude", tricky_prompt) == true, "claude accepts normal prompt")
    local fresh_with_prompt = command.create_launch_argv_from_plan(
        config, worktree, { kind = "claude", sessionId = session_id, isResume = false }, home_directory, tricky_prompt
    )
    assert(
        vim.deep_equal(fresh_with_prompt, { "cl", "--model", "opus", "--session-id", session_id, "--", tricky_prompt }),
        "fresh claude with tricky prompt passes -- delimiter"
    )

    local transcript_directory = home_directory .. "/.claude/projects/-tmp-my-repo-work-pr-7"
    vim.fn.mkdir(transcript_directory, "p")
    vim.fn.writefile({ "{}" }, transcript_directory .. "/" .. session_id .. ".jsonl")
    assert(command.has_claude_transcript(worktree, session_id, home_directory), "transcript detected")

    local resumed_with_prompt = command.create_launch_argv_from_plan(
        config, worktree, { kind = "claude", sessionId = session_id, isResume = true }, home_directory, tricky_prompt
    )
    assert(
        vim.deep_equal(resumed_with_prompt, { "cl", "--model", "opus", "--resume", session_id, "--", tricky_prompt }),
        "resumed claude with prompt uses --resume and --"
    )
end

local function test_claude_launch_argv_omits_oversized_prompt()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000001"
    local config = { agent = "claude", claude_cmd = "cl --model opus", codex_cmd = "codex" }
    local oversized_prompt = string.rep("x", command.MAX_CLI_PROMPT_BYTES + 1)

    assert(command.can_use_cli_initial_prompt("claude", oversized_prompt) == false, "oversized prompt rejected")
    local oversized_argv = command.create_launch_argv_from_plan(
        config, worktree, { kind = "claude", sessionId = session_id, isResume = false }, home_directory, oversized_prompt
    )
    assert(vim.deep_equal(oversized_argv, { "cl", "--model", "opus", "--session-id", session_id }), "oversized prompt omitted from CLI argv")
end

local function test_codex_and_missing_session_id_launch_argv()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000001"
    local config = { agent = "claude", claude_cmd = "cl --model opus", codex_cmd = "codex" }

    assert(command.can_use_cli_initial_prompt("codex", "hello") == false, "codex never uses CLI initial prompt")
    local codex_with_prompt = command.create_launch_argv_from_plan(
        config, worktree, { kind = "codex", sessionId = session_id, isResume = true }, home_directory, "hello"
    )
    assert(
        vim.deep_equal(codex_with_prompt, create_expected_codex_argv({ "codex" }, session_id)),
        "codex omits prompt and appends default queue keymap overrides before resume"
    )

    for _, missing_id in ipairs({ vim.NIL, "" }) do
        local no_id_with_prompt = command.create_launch_argv_from_plan(
            { claude_cmd = "cl" }, worktree, { kind = "claude", sessionId = missing_id, isResume = false }, home_directory, "run this"
        )
        assert(vim.deep_equal(no_id_with_prompt, { "cl", "--", "run this" }), "missing sessionId still preserves -- prompt")
    end
end

local function test_claude_launch_argv_forwards_or_preserves_explicit_model_and_effort()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000002"
    local prompt = "fix the widget"

    local configured = command.create_launch_argv_from_plan(
        { claude_cmd = "cl", claude_model = "opus", claude_effort = " medium " },
        worktree,
        { kind = "claude", sessionId = session_id, isResume = false },
        home_directory,
        prompt
    )
    assert(
        vim.deep_equal(configured, { "cl", "--model", "opus", "--effort", "medium", "--session-id", session_id, "--", prompt }),
        "configured model and effort are passed before the session and prompt: " .. vim.inspect(configured)
    )

    local explicit = command.create_launch_argv_from_plan(
        { claude_cmd = { "cl", "--model=sonnet", "--effort", "high" }, claude_model = "opus", claude_effort = "medium" },
        worktree,
        { kind = "claude", sessionId = session_id, isResume = false },
        home_directory,
        prompt
    )
    assert(
        vim.deep_equal(explicit, { "cl", "--model=sonnet", "--effort", "high", "--session-id", session_id, "--", prompt }),
        "command flags keep their model and effort: " .. vim.inspect(explicit)
    )
end

local function test_launch_argv_ignores_blank_and_codex_claude_model_effort()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000002"

    local blank = command.create_launch_argv_from_plan(
        { claude_cmd = "cl", claude_model = "  ", claude_effort = "" }, worktree, { kind = "claude" }, home_directory, nil
    )
    assert(vim.deep_equal(blank, { "cl" }), "blank model and effort add no flags: " .. vim.inspect(blank))

    local codex = command.create_launch_argv_from_plan(
        { agent = "codex", codex_cmd = "codex", claude_model = "opus", claude_effort = "medium" },
        worktree,
        { kind = "codex", sessionId = session_id, isResume = true },
        home_directory,
        "fix the widget"
    )
    assert(
        vim.deep_equal(codex, create_expected_codex_argv({ "codex" }, session_id)),
        "codex ignores claude model and effort: " .. vim.inspect(codex)
    )
end

local function test_codex_launch_argv_defaults_queue_overrides_and_respects_false()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000003"
    local fresh_plan = { kind = "codex", sessionId = session_id, isResume = false }
    local resume_plan = { kind = "codex", sessionId = session_id, isResume = true }

    assert(vim.deep_equal(command.create_launch_argv_from_plan(ava_review.defaults, worktree, fresh_plan, home_directory), create_expected_codex_argv({ "codex" })), "default config enables queue overrides")
    assert(vim.deep_equal(command.create_launch_argv_from_plan({ codex_cmd = "codex" }, worktree, fresh_plan, home_directory), create_expected_codex_argv({ "codex" })), "omitted flag enables overrides")
    assert(vim.deep_equal(command.create_launch_argv_from_plan({ codex_cmd = "codex", agent_queue_messages = true }, worktree, fresh_plan, home_directory), create_expected_codex_argv({ "codex" })), "explicit true enables overrides")

    local quoted_resume = command.create_launch_argv_from_plan({ codex_cmd = "codex --profile 'my profile'" }, worktree, resume_plan, home_directory)
    assert(vim.deep_equal(quoted_resume, create_expected_codex_argv({ "codex", "--profile", "my profile" }, session_id)), "quoted codex_cmd places overrides before resume")

    local input_argv = { "codex", "--model", "o3" }
    local table_resume = command.create_launch_argv_from_plan({ codex_cmd = input_argv }, worktree, resume_plan, home_directory)
    assert(vim.deep_equal(table_resume, create_expected_codex_argv({ "codex", "--model", "o3" }, session_id)), "table codex_cmd places overrides before resume")
    assert(vim.deep_equal(input_argv, { "codex", "--model", "o3" }), "caller codex_cmd table is not mutated")

    assert(vim.deep_equal(command.create_launch_argv_from_plan({ codex_cmd = "codex", agent_queue_messages = false }, worktree, fresh_plan, home_directory), { "codex" }), "false omits fresh overrides")
    assert(vim.deep_equal(command.create_launch_argv_from_plan({ codex_cmd = "codex", agent_queue_messages = false }, worktree, resume_plan, home_directory), { "codex", "resume", session_id }), "false omits resume overrides")

    local unrelated = command.create_launch_argv_from_plan({ codex_cmd = 'codex -c model="o3"' }, worktree, fresh_plan, home_directory)
    assert(vim.deep_equal(unrelated, create_expected_codex_argv({ "codex", "-c", "model=o3" })), "unrelated -c keeps default queue overrides")
    assert(vim.deep_equal(command.create_launch_argv_from_plan({ claude_cmd = "cl", agent_queue_messages = false }, worktree, { kind = "claude", sessionId = session_id, isResume = false }, home_directory), { "cl", "--session-id", session_id }), "claude argv ignores agent_queue_messages")
end

local function test_codex_launch_argv_skips_defaults_when_codex_cmd_sets_composer_keymap()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000003"
    local fresh_plan = { kind = "codex", sessionId = session_id, isResume = false }
    local resume_plan = { kind = "codex", sessionId = session_id, isResume = true }

    local override_cases = {
        { command_spec = "codex -c tui.keymap.composer.queue=tab", expected = { "codex", "-c", "tui.keymap.composer.queue=tab" } },
        { command_spec = "codex -ctui.keymap.composer.queue=tab", expected = { "codex", "-ctui.keymap.composer.queue=tab" } },
        { command_spec = "codex --config=tui.keymap.composer.submit=enter", expected = { "codex", "--config=tui.keymap.composer.submit=enter" } },
        { command_spec = { "codex", "-c", 'tui.keymap.composer.queue = ["tab"]' }, expected = { "codex", "-c", 'tui.keymap.composer.queue = ["tab"]' } },
        { command_spec = { "codex", "--config", "tui.keymap.composer={}" }, expected = { "codex", "--config", "tui.keymap.composer={}" } },
        { command_spec = { "codex", "-c=tui.keymap={}" }, expected = { "codex", "-c=tui.keymap={}" } },
    }
    for _, test_case in ipairs(override_cases) do
        local actual = command.create_launch_argv_from_plan({ codex_cmd = test_case.command_spec, agent_queue_messages = true }, worktree, fresh_plan, home_directory)
        assert(vim.deep_equal(actual, test_case.expected), "explicit codex_cmd keymap override skips defaults: " .. vim.inspect(actual))
    end

    local resumed_override = command.create_launch_argv_from_plan({ codex_cmd = "codex -ctui.keymap.composer.queue=tab" }, worktree, resume_plan, home_directory)
    assert(vim.deep_equal(resumed_override, { "codex", "-ctui.keymap.composer.queue=tab", "resume", session_id }), "explicit override on resume skips defaults")
end

local function test_claude_vim_mode_detects_editor_mode_from_settings_json()
    local home_directory = vim.fn.tempname()
    assert(command.is_claude_vim_mode_enabled(home_directory, "") == false, "missing settings file is false")

    vim.fn.mkdir(home_directory .. "/.claude", "p")
    vim.fn.writefile({ '{"editorMode":"vim"}' }, home_directory .. "/.claude/settings.json")
    assert(command.is_claude_vim_mode_enabled(home_directory, "") == true, "vim editorMode detected in home")

    vim.fn.writefile({ '{"editorMode":"emacs"}' }, home_directory .. "/.claude/settings.json")
    assert(command.is_claude_vim_mode_enabled(home_directory, "") == false, "emacs editorMode returns false")

    vim.fn.writefile({ '{ invalid json' }, home_directory .. "/.claude/settings.json")
    assert(command.is_claude_vim_mode_enabled(home_directory, "") == false, "malformed JSON returns false safely")

    local custom_config_directory = vim.fn.tempname()
    vim.fn.mkdir(custom_config_directory, "p")
    vim.fn.writefile({ '{"editorMode":"vim"}' }, custom_config_directory .. "/settings.json")
    assert(command.is_claude_vim_mode_enabled(home_directory, custom_config_directory) == true, "custom config dir overrides home")
end

local function test_extract_prompt_preview_items_truncates_and_caps_preview_list()
    local prompt = table.concat({
        "Address 7 local review comments on PR #7 (octo/widgets).",
        "First run `ava-review guide`.",
        "",
        "1. [loc-1] src/a.rs:L7",
        "   New comment: rename",
        "2. [loc-2] src/b.rs:L10-12",
        "3. [loc-3] src/c.rs",
        "4. [loc-4] PR",
        "5. [loc-5] src/e.rs:L1",
        "6. [loc-6] src/f.rs:L2",
        "7. [loc-7] src/g.rs:L3",
    }, "\n")
    local items = command.extract_prompt_preview_items(prompt)
    assert(
        vim.deep_equal(items, { "src/a.rs:L7", "src/b.rs:L10-12", "src/c.rs", "PR", "src/e.rs:L1", "... and 2 more" }),
        "preview caps at 5 items plus remainder: " .. vim.inspect(items)
    )
end

test_parse_command_argv_splits_quoted_tokens_preserves_tables_and_uses_fallback_when_blank()
test_claude_launch_argv_uses_session_id_and_resume_with_prompt()
test_claude_launch_argv_omits_oversized_prompt()
test_codex_and_missing_session_id_launch_argv()
test_claude_launch_argv_forwards_or_preserves_explicit_model_and_effort()
test_launch_argv_ignores_blank_and_codex_claude_model_effort()
test_codex_launch_argv_defaults_queue_overrides_and_respects_false()
test_codex_launch_argv_skips_defaults_when_codex_cmd_sets_composer_keymap()
test_claude_vim_mode_detects_editor_mode_from_settings_json()
test_extract_prompt_preview_items_truncates_and_caps_preview_list()

print("agent_command_spec: ok")

assert(not require("ava-review.agent.command").can_use_cli_initial_prompt("claude", "/review-prep --comparison ."))
