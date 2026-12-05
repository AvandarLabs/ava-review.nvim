-- Launch argv, cold-start send, warm send, prepass, and queue toggle integration specs.
local ava_review = require("ava-review")
local session = require("ava-review.session")
local agent = require("ava-review.agent")

local EXPECTED_CODEX_QUEUE_ARGS = {
    "-c",
    'tui.keymap.composer.queue=["enter","tab"]',
    "-c",
    'tui.keymap.composer.submit=["ctrl-enter","ctrl-x ctrl-s"]',
}

local function test_claude_slug_and_launch_argv_use_resume_only_when_transcript_exists()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000001"
    local slug = agent.build_claude_project_slug_from_worktree(worktree)
    assert(slug == "-tmp-my-repo-work-pr-7", "unexpected slug: " .. slug)
    assert(not agent.has_claude_transcript(worktree, session_id, home_directory), "transcript missing initially")

    local config = { agent = "claude", claude_cmd = "claude", codex_cmd = "codex" }
    local first_claude = agent.create_launch_argv_from_plan(config, worktree, { kind = "claude", sessionId = session_id, isResume = false }, home_directory)
    assert(vim.deep_equal(first_claude, { "claude", "--session-id", session_id }), "first claude argv")

    local resume_missing = agent.create_launch_argv_from_plan(config, worktree, { kind = "claude", sessionId = session_id, isResume = true }, home_directory)
    assert(vim.deep_equal(resume_missing, { "claude", "--session-id", session_id }), "claude fallback when transcript missing")

    local transcript_directory = home_directory .. "/.claude/projects/" .. slug
    vim.fn.mkdir(transcript_directory, "p")
    vim.fn.writefile({ "{}" }, transcript_directory .. "/" .. session_id .. ".jsonl")
    assert(agent.has_claude_transcript(worktree, session_id, home_directory), "transcript exists")

    local resume_present = agent.create_launch_argv_from_plan(config, worktree, { kind = "claude", sessionId = session_id, isResume = true }, home_directory)
    assert(vim.deep_equal(resume_present, { "claude", "--resume", session_id }), "claude resume argv")
end

local function test_codex_launch_argv_appends_queue_keymap_overrides_unless_disabled()
    local home_directory = vim.fn.tempname()
    local worktree = "/tmp/my_repo.work/pr-7"
    local session_id = "00000000-0000-4000-8000-000000000001"
    local config = { agent = "claude", claude_cmd = "claude", codex_cmd = "codex" }

    local fresh_codex = agent.create_launch_argv_from_plan(config, worktree, { kind = "codex", sessionId = session_id, isResume = false }, home_directory)
    assert(
        vim.deep_equal(fresh_codex, { "codex", EXPECTED_CODEX_QUEUE_ARGS[1], EXPECTED_CODEX_QUEUE_ARGS[2], EXPECTED_CODEX_QUEUE_ARGS[3], EXPECTED_CODEX_QUEUE_ARGS[4] }),
        "fresh codex argv includes queue keymap overrides"
    )

    local resume_codex = agent.create_launch_argv_from_plan(config, worktree, { kind = "codex", sessionId = session_id, isResume = true }, home_directory)
    assert(
        vim.deep_equal(resume_codex, { "codex", EXPECTED_CODEX_QUEUE_ARGS[1], EXPECTED_CODEX_QUEUE_ARGS[2], EXPECTED_CODEX_QUEUE_ARGS[3], EXPECTED_CODEX_QUEUE_ARGS[4], "resume", session_id }),
        "resume codex argv includes queue keymap overrides before resume"
    )

    local codex_no_queue = agent.create_launch_argv_from_plan(
        { agent = "codex", codex_cmd = "codex", agent_queue_messages = false },
        worktree,
        { kind = "codex", sessionId = session_id, isResume = true },
        home_directory
    )
    assert(vim.deep_equal(codex_no_queue, { "codex", "resume", session_id }), "agent_queue_messages = false omits codex overrides")
end

local function test_agent_reexports_bracketed_paste_submit_bytes_and_command_helpers()
    local home_directory = vim.fn.tempname()
    local dirty_prompt = "Line 1 \27[201~injected\27[31m text"
    assert(agent.build_bracketed_paste_from_prompt(dirty_prompt) == "\27[200~Line 1 [201~injected[31m text\27[201~", "bracketed paste strips ESC bytes")
    assert(agent.profile_to_submit_bytes({ submitKey = "tab" }) == "\t", "tab submit byte")
    assert(agent.profile_to_submit_bytes({ submitKey = "enter" }) == "\r", "enter submit byte")
    assert(agent.profile_to_submit_bytes(nil) == "\r", "default submit byte")
    assert(agent.get_submit_bytes_from_config({ agent_queue_messages = true }, { submitKey = "enter" }, "claude") == "\24\r", "claude queue submit chord")
    assert(agent.get_submit_bytes_from_config({ agent_queue_messages = false }, { submitKey = "tab" }, "codex") == "\r", "codex opt-out enter submit")
    assert(vim.deep_equal(agent.parse_command_argv("cl --model opus", "claude"), { "cl", "--model", "opus" }), "re-exports parse_command_argv")
    assert(agent.is_claude_vim_mode_enabled(home_directory, "") == false, "re-exports is_claude_vim_mode_enabled")
end

local function test_launch_argv_omits_session_flags_when_session_id_is_missing()
    local config = { agent = "claude", claude_cmd = "claude", codex_cmd = "codex" }
    local worktree = "/tmp/my_repo.work/pr-7"
    for _, missing_id in ipairs({ vim.NIL, "" }) do
        assert(vim.deep_equal(agent.create_launch_argv_from_plan(config, worktree, { kind = "claude", sessionId = missing_id, isResume = false }), { "claude" }), "claude ignores missing sessionId on launch")
        assert(vim.deep_equal(agent.create_launch_argv_from_plan(config, worktree, { kind = "claude", sessionId = missing_id, isResume = true }), { "claude" }), "claude ignores missing sessionId on resume")
        assert(
            vim.deep_equal(
                agent.create_launch_argv_from_plan(config, worktree, { kind = "codex", sessionId = missing_id, isResume = true }),
                { "codex", EXPECTED_CODEX_QUEUE_ARGS[1], EXPECTED_CODEX_QUEUE_ARGS[2], EXPECTED_CODEX_QUEUE_ARGS[3], EXPECTED_CODEX_QUEUE_ARGS[4] }
            ),
            "codex ignores missing sessionId on resume while keeping queue overrides"
        )
    end
end

local function test_cold_start_send_cancel_leaves_agent_unspawned_and_skips_confirm(context)
    local helpers = context.helpers
    local review = context.review
    session.send_current()
    assert(vim.wait(3000, function() return helpers.find_floating_window("Send to Coding Agent") ~= nil end), "send opens confirmation modal")
    local modal_text = helpers.current_text()
    assert(modal_text:find("Send 1 local review thread to Claude?", 1, true) ~= nil, "modal shows exact count: " .. modal_text)
    helpers.press_key("q")
    assert(helpers.find_floating_window("Send to Coding Agent") == nil, "q closes confirmation modal")
    assert(review.agent == nil, "canceled send never spawns agent")
    assert(#helpers.read_requests(context.engine_log, "confirmSend") == 0, "canceled send never calls confirmSend")
end

local function test_cold_start_send_confirm_passes_prompt_via_cli_argv_and_preserves_focus(context)
    local helpers = context.helpers
    local review = context.review
    local origin_window = vim.api.nvim_get_current_win()

    session.send_current()
    assert(vim.wait(3000, function() return helpers.find_floating_window("Send to Coding Agent") ~= nil end), "second send opens confirmation modal")
    helpers.press_key("<CR>")

    assert(vim.wait(3000, function() return #helpers.read_requests(context.engine_log, "confirmSend") == 1 end), "confirmed cold-start send confirms round")
    assert(review.agent ~= nil and review.agent.win ~= nil and vim.api.nvim_win_is_valid(review.agent.win), "agent split opened")
    assert(vim.api.nvim_get_current_win() == origin_window, "cold-start send preserves focus in review buffer")
    assert(vim.bo[review.agent.buf].bufhidden == "hide", "agent terminal sets bufhidden = hide")

    assert(vim.wait(3000, function()
        return vim.fn.filereadable(context.metadata_log) == 1 and #vim.fn.readfile(context.metadata_log) == 1
    end), "fake agent recorded cold-start launch metadata")
    local metadata_line = vim.fn.readfile(context.metadata_log)[1]
    local expected_cwd = vim.uv.fs_realpath(context.worktree) or context.worktree
    assert(metadata_line:find(expected_cwd .. "|/tmp/ava-review-fake.sock|7|", 1, true) == 1, "agent env and cwd: " .. metadata_line)
    assert(metadata_line:find("--session-id 00000000-0000-4000-8000-000000000001 -- Review local thread loc-1", 1, true) ~= nil, "cold-start passed -- prompt: " .. metadata_line)

    local first_confirm = helpers.read_requests(context.engine_log, "confirmSend")[1]
    assert(first_confirm.params.kind == "send", "confirmSend kind is send")
    assert(vim.deep_equal(first_confirm.params.threadIds, { "loc-1" }), "confirmSend includes loc-1")
end

local function test_agent_window_close_and_toggle_reuse_live_buffer_and_job(context)
    local review = context.review
    local main_window_module = require("ava-review.views.main_window")
    local agent_window = review.agent.win
    local agent_buffer = review.agent.buf
    local agent_job = review.agent.job

    assert(vim.w[agent_window].ava_review_side == true, "agent window marked as ava_review_side")
    assert(vim.wo[agent_window].winfixwidth == true, "agent window sets winfixwidth")
    assert(main_window_module.find(review) ~= agent_window, "main_window.find skips agent side window")
    assert(vim.api.nvim_win_get_position(agent_window)[2] > vim.api.nvim_win_get_position(review.panel.win)[2], "agent split is on the right")

    vim.api.nvim_win_close(agent_window, true)
    assert(vim.wait(1000, function() return review.agent.win == nil end), "WinClosed hides without killing job")
    assert(vim.api.nvim_buf_is_valid(agent_buffer) and agent.has_live_agent(review), "buffer and job stay alive after window close")

    session.agent_current()
    vim.cmd("stopinsert")
    assert(review.agent.win ~= nil and vim.api.nvim_win_is_valid(review.agent.win), "toggle re-shows window")
    assert(review.agent.buf == agent_buffer and review.agent.job == agent_job, "reuses existing buffer and job")
    assert(#vim.fn.readfile(context.metadata_log) == 1, "does not spawn a second job")

    session.agent_current()
    assert(review.agent.win == nil, "toggle hides window")
end

local function test_warm_single_thread_send_reveals_split_without_stealing_focus_and_pastes_queued_chord(context)
    local helpers = context.helpers
    local review = context.review
    local origin_window = review.panel.win
    vim.api.nvim_set_current_win(origin_window)
    agent.send(review, "loc-1")
    assert(vim.wait(3000, function() return helpers.find_floating_window("Send to Coding Agent") ~= nil end), "single-thread send opens confirmation modal")
    helpers.press_key("<CR>")
    assert(vim.wait(3000, function() return #helpers.read_requests(context.engine_log, "confirmSend") == 2 end), "warm single-thread agent.send confirms")
    assert(review.agent.win ~= nil and vim.api.nvim_win_is_valid(review.agent.win), "warm send auto-reveals agent panel")
    assert(vim.api.nvim_get_current_win() == origin_window, "warm send preserves focus in review buffer")
    local prepare_requests = helpers.read_requests(context.engine_log, "prepareSend")
    assert(prepare_requests[3].params.threadId == "loc-1", "single-thread prepareSend passes threadId")
    assert(vim.wait(3000, function()
        return context.read_bytes(context.capture_file):find("\27[200~Review local thread loc-1\27[201~\24\r", 1, true) ~= nil
    end), "warm send prompt pasted with bracketed paste and queued Ctrl+X Enter")
end

local function test_prepass_delivers_over_pty_without_confirmation_modal(context)
    local helpers = context.helpers
    session.prepass_current()
    assert(vim.wait(3000, function() return #helpers.read_requests(context.engine_log, "confirmSend") == 3 end), ":AvaReview prepass confirms")
    assert(vim.wait(3000, function()
        return context.read_bytes(context.capture_file):find("\27[200~Run pre-pass review\27[201~\24\r", 1, true) ~= nil
    end), "prepass prompt pasted with queued Ctrl+X Enter")
    local prepass_confirm = helpers.read_requests(context.engine_log, "confirmSend")[3]
    assert(prepass_confirm.params.kind == "prepass", "confirmSend kind is prepass")
    assert(vim.deep_equal(prepass_confirm.params.threadIds, {}), "prepass confirmSend threadIds is empty array")
end

local function test_disabling_agent_queue_messages_submits_warm_claude_prompt_with_plain_cr(context)
    local helpers = context.helpers
    local confirm_before_opt_out = #helpers.read_requests(context.engine_log, "confirmSend")
    ava_review.config.agent_queue_messages = false
    agent.deliver_dispatch(context.review, {
        round = 4,
        kind = "send",
        threadIds = { "loc-1" },
        prompt = "Immediate steer prompt",
        profile = { submitKey = "enter", submitDelayMs = 20 },
    })
    assert(vim.wait(3000, function() return #helpers.read_requests(context.engine_log, "confirmSend") == confirm_before_opt_out + 1 end), "opt-out warm dispatch confirms")
    assert(vim.wait(3000, function()
        return context.read_bytes(context.capture_file):find("\27[200~Immediate steer prompt\27[201~\r", 1, true) ~= nil
    end), "agent_queue_messages = false delivers plain CR")
    ava_review.config.agent_queue_messages = true
end

return function(context)
    test_claude_slug_and_launch_argv_use_resume_only_when_transcript_exists()
    test_codex_launch_argv_appends_queue_keymap_overrides_unless_disabled()
    test_agent_reexports_bracketed_paste_submit_bytes_and_command_helpers()
    test_launch_argv_omits_session_flags_when_session_id_is_missing()
    test_cold_start_send_cancel_leaves_agent_unspawned_and_skips_confirm(context)
    test_cold_start_send_confirm_passes_prompt_via_cli_argv_and_preserves_focus(context)
    test_agent_window_close_and_toggle_reuse_live_buffer_and_job(context)
    test_warm_single_thread_send_reveals_split_without_stealing_focus_and_pastes_queued_chord(context)
    test_prepass_delivers_over_pty_without_confirmation_modal(context)
    test_disabling_agent_queue_messages_submits_warm_claude_prompt_with_plain_cr(context)
end
