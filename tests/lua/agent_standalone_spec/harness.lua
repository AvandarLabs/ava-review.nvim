-- Shared fake-agent harness helpers for standalone agent panel specs.
local M = {}

function M.read_bytes(path)
    local file_descriptor = vim.uv.fs_open(path, "r", 438)
    if not file_descriptor then
        return ""
    end
    local stat = vim.uv.fs_fstat(file_descriptor)
    local data = stat and stat.size > 0 and vim.uv.fs_read(file_descriptor, stat.size, 0) or ""
    vim.uv.fs_close(file_descriptor)
    return data or ""
end

function M.create_fake_agent_script(script_path, metadata_log, capture_file)
    local lines = {
        "#!/bin/sh",
        "printf '%s\\n' \"$PWD|${AVA_REVIEW_SOCKET-UNSET}|${AVA_REVIEW_PR-UNSET}|${AVA_REVIEW_DIR-UNSET}|${AVA_REVIEW_COMPARISON-UNSET}|$*\" >> "
            .. vim.fn.shellescape(metadata_log),
        "printf '\\033[?2004h'",
        "stty raw -echo 2>/dev/null || true",
        "exec cat >> " .. vim.fn.shellescape(capture_file),
    }
    vim.fn.writefile(lines, script_path)
    vim.uv.fs_chmod(script_path, 493)
end

function M.create_temp_directory()
    local directory = vim.fn.tempname()
    vim.fn.mkdir(directory, "p")
    return vim.uv.fs_realpath(directory) or vim.fs.normalize(directory)
end

function M.canonical_path(path)
    return (vim.uv.fs_realpath(path) or vim.fs.normalize(path)):gsub("/+$", "")
end

function M.has_notification(notifications, needle, level)
    for _, item in ipairs(notifications) do
        if (level == nil or item.level == level) and item.message:find(needle, 1, true) ~= nil then
            return true
        end
    end
    return false
end

function M.setup_harness(root, ava_review)
    local scratch_directory = M.create_temp_directory()
    local metadata_log = scratch_directory .. "/meta.log"
    local capture_file = scratch_directory .. "/pty.log"
    local fake_agent = scratch_directory .. "/fake-agent.sh"
    M.create_fake_agent_script(fake_agent, metadata_log, capture_file)

    local notifications = {}
    require("ava-review.notify").set_listener(function(_, message, level)
        notifications[#notifications + 1] = { message = message, level = level }
    end)

    ava_review.setup({
        binary = root .. "/tests/lua/fixtures/fake_engine.sh",
        claude_cmd = fake_agent,
        claude_model = "opus",
        claude_effort = "medium",
        codex_cmd = fake_agent,
        agent = "claude",
        agent_width = 50,
        agent_direction = "vertical",
        agent_load_toggleterm = false,
        agent_submit_delay_ms = 20,
        agent_chord_delay_ms = 10,
        agent_ready_settle_ms = 10,
        agent_ready_timeout_ms = 200,
    })
    return {
        scratch_directory = scratch_directory,
        metadata_log = metadata_log,
        capture_file = capture_file,
        fake_agent = fake_agent,
        notifications = notifications,
    }
end

return M
