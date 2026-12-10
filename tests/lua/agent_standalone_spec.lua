-- Specs for per-tab standalone coding-agent panels outside review sessions and
-- native visual code-range insertion in standalone and review tabs.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")

local ava_review = require("ava-review")
local session = require("ava-review.session")
local agent = require("ava-review.agent")
local standalone = require("ava-review.agent.standalone")
local view_mode = require("ava-review.view_mode")

local function read_bytes(path)
    local file_descriptor = vim.uv.fs_open(path, "r", 438)
    if not file_descriptor then
        return ""
    end
    local stat = vim.uv.fs_fstat(file_descriptor)
    local data = stat and stat.size > 0 and vim.uv.fs_read(file_descriptor, stat.size, 0) or ""
    vim.uv.fs_close(file_descriptor)
    return data or ""
end

local function create_fake_agent_script(script_path, metadata_log, capture_file)
    local lines = {
        "#!/bin/sh",
        "printf '%s\\n' \"$PWD|${AVA_REVIEW_SOCKET:-UNSET}|${AVA_REVIEW_PR:-UNSET}|${AVA_REVIEW_DIR:-UNSET}|${AVA_REVIEW_COMPARISON:-UNSET}|$*\" >> "
            .. vim.fn.shellescape(metadata_log),
        "printf '\\033[?2004h'",
        "stty raw -echo 2>/dev/null || true",
        "exec cat >> " .. vim.fn.shellescape(capture_file),
    }
    vim.fn.writefile(lines, script_path)
    vim.uv.fs_chmod(script_path, 493)
end

local function create_temp_dir()
    local directory = vim.fn.tempname()
    vim.fn.mkdir(directory, "p")
    return vim.uv.fs_realpath(directory) or vim.fs.normalize(directory)
end

local function canonical(path)
    return (vim.uv.fs_realpath(path) or vim.fs.normalize(path)):gsub("/+$", "")
end

local function setup_harness()
    local scratch = create_temp_dir()
    local metadata_log = scratch .. "/meta.log"
    local capture_file = scratch .. "/pty.log"
    local fake_agent = scratch .. "/fake-agent.sh"
    create_fake_agent_script(fake_agent, metadata_log, capture_file)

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
        scratch = scratch,
        metadata_log = metadata_log,
        capture_file = capture_file,
        fake_agent = fake_agent,
        notifications = notifications,
    }
end

local function has_notification(notifications, needle, level)
    for _, item in ipairs(notifications) do
        if (level == nil or item.level == level) and item.message:find(needle, 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function test_standalone_toggle_launches_clean_env_isolates_session_and_hides_without_quitting(harness)
    local dir_one = create_temp_dir()
    vim.cmd("tabnew")
    local tab_one = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(dir_one))

    vim.env.AVA_REVIEW_SOCKET = "/tmp/leaked.sock"
    vim.env.AVA_REVIEW_PR = "999"
    vim.env.AVA_REVIEW_DIR = "/tmp/leaked-dir"
    vim.env.AVA_REVIEW_COMPARISON = "main..HEAD"

    agent.toggle_or_insert()
    local host = standalone.by_tab[tab_one]
    assert(host ~= nil and host.is_standalone == true, "standalone host created for tab")
    assert(agent.has_live_agent(host) and agent.is_open(host), "standalone agent opened")
    vim.cmd("stopinsert")

    assert(session.current() == nil, "session.current() stays nil for standalone agent")
    assert(next(session.by_tab) == nil, "session.by_tab stays empty for standalone agent")
    assert(ava_review.statusline() == "", "statusline() stays empty for standalone agent")

    assert(vim.wait(2000, function() return vim.fn.filereadable(harness.metadata_log) == 1 end), "standalone agent ran")
    local meta_line = vim.fn.readfile(harness.metadata_log)[1] or ""
    assert(meta_line:find(canonical(dir_one) .. "|UNSET|UNSET|UNSET|UNSET|--model opus --effort medium", 1, true) ~= nil, "standalone launch env and argv: " .. meta_line)
    assert(meta_line:find("--session-id", 1, true) == nil and meta_line:find("--resume", 1, true) == nil, "standalone skips session flags: " .. meta_line)

    vim.env.AVA_REVIEW_SOCKET = nil
    vim.env.AVA_REVIEW_PR = nil
    vim.env.AVA_REVIEW_DIR = nil
    vim.env.AVA_REVIEW_COMPARISON = nil

    local original_buf, original_job = host.agent.buf, host.agent.job
    agent.toggle_or_insert()
    assert(not agent.is_open(host) and agent.has_live_agent(host), "second toggle hides without quitting")

    agent.toggle_or_insert()
    vim.cmd("stopinsert")
    assert(agent.is_open(host) and host.agent.buf == original_buf and host.agent.job == original_job, "third toggle reuses live agent")

    standalone.close_tab(tab_one)
    assert(standalone.by_tab[tab_one] == nil, "close_tab removes standalone host")
    assert(not vim.api.nvim_buf_is_valid(original_buf), "close_tab wipes buffer")
    assert(vim.fn.jobwait({ original_job }, 2000)[1] ~= -1, "close_tab stops job")
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(dir_one, "rf")
end

local function test_per_tab_isolation_tabclose_cleanup_and_tcd_respawn(harness)
    local dir_one = create_temp_dir()
    local dir_two = create_temp_dir()
    local dir_three = create_temp_dir()

    vim.cmd("tabnew")
    local tab_one = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(dir_one))
    agent.toggle_or_insert("claude")
    vim.cmd("stopinsert")
    local host_one = standalone.by_tab[tab_one]
    assert(host_one ~= nil and agent.has_live_agent(host_one), "tab 1 agent started")

    vim.cmd("tabnew")
    local tab_two = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(dir_two))
    agent.toggle_or_insert("codex")
    vim.cmd("stopinsert")
    local host_two = standalone.by_tab[tab_two]
    assert(host_two ~= nil and host_two ~= host_one and host_two.agent.kind == "codex", "tab 2 has independent codex host")

    assert(vim.wait(2000, function()
        local joined = table.concat(vim.fn.readfile(harness.metadata_log), "\n")
        return joined:find(canonical(dir_one), 1, true) ~= nil and joined:find(canonical(dir_two), 1, true) ~= nil
    end), "both tabs launched in their own cwd")

    local job_two, buf_two = host_two.agent.job, host_two.agent.buf
    vim.cmd("tabclose!")
    assert(vim.wait(2000, function() return standalone.by_tab[tab_two] == nil end), "TabClosed cleans up tab 2 standalone host")
    assert(vim.fn.jobwait({ job_two }, 2000)[1] ~= -1, "TabClosed stops tab 2 job")
    assert(not vim.api.nvim_buf_is_valid(buf_two), "TabClosed wipes tab 2 buffer")
    assert(agent.has_live_agent(host_one), "tab 1 standalone agent survives tab 2 close")

    -- Respawn after exit uses updated :tcd directory.
    vim.api.nvim_set_current_tabpage(tab_one)
    vim.fn.jobstop(host_one.agent.job)
    assert(vim.wait(2000, function() return host_one.agent.exited == true end), "tab 1 job marked exited")
    agent.toggle_or_insert()
    assert(not agent.is_open(host_one), "toggling exited open agent closes its window")
    vim.cmd.tcd(vim.fn.fnameescape(dir_three))
    local count_before = #vim.fn.readfile(harness.metadata_log)
    agent.toggle_or_insert()
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function() return #vim.fn.readfile(harness.metadata_log) > count_before end), "respawn logged metadata")
    local respawn_line = vim.fn.readfile(harness.metadata_log)[#vim.fn.readfile(harness.metadata_log)] or ""
    assert(respawn_line:find(canonical(dir_three), 1, true) ~= nil, "respawned agent uses updated :tcd: " .. respawn_line)

    standalone.close_tab(tab_one)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(dir_one, "rf")
    vim.fn.delete(dir_two, "rf")
    vim.fn.delete(dir_three, "rf")
end

local function test_standalone_breakout_tab_toggle_and_hidden_tabclose_cleanup()
    local saved_direction = ava_review.config.agent_direction
    ava_review.config.agent_direction = "tab"

    vim.cmd("tabnew")
    local origin_tab = vim.api.nvim_get_current_tabpage()
    agent.toggle_or_insert()
    vim.cmd("stopinsert")
    local host = standalone.by_tab[origin_tab]
    assert(host ~= nil and agent.has_live_agent(host), "breakout standalone agent live")
    local agent_tab = vim.api.nvim_win_get_tabpage(host.agent.win)
    assert(agent_tab ~= origin_tab and vim.api.nvim_get_current_tabpage() == agent_tab, "opened in breakout tab")

    agent.toggle_or_insert()
    assert(vim.api.nvim_get_current_tabpage() == origin_tab, "toggle from breakout tab returns to origin tab")
    assert(not agent.is_open(host) and agent.has_live_agent(host), "breakout hide keeps agent live")

    local hidden_job, hidden_buf = host.agent.job, host.agent.buf
    vim.cmd("tabclose!")
    assert(vim.wait(2000, function() return standalone.by_tab[origin_tab] == nil end), "closing origin tab cleans hidden standalone host")
    assert(vim.fn.jobwait({ hidden_job }, 2000)[1] ~= -1, "closing origin tab stops hidden job")
    assert(not vim.api.nvim_buf_is_valid(hidden_buf), "closing origin tab wipes hidden buffer")

    ava_review.config.agent_direction = saved_direction
end

local function test_visual_selection_insert_in_standalone_tab_and_invalid_buffer_warning(harness)
    local dir = create_temp_dir()
    local file_path = dir .. "/sample.lua"
    vim.fn.writefile({ "line1", "line2", "line3", "line4" }, file_path)

    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(dir))
    vim.cmd("edit " .. vim.fn.fnameescape(file_path))
    local file_buf = vim.api.nvim_get_current_buf()
    local normalized_path = vim.fs.normalize(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(file_buf), ":p"))

    -- Unnamed buffer warns and does NOT launch a standalone agent when closed.
    local scratch_buf = vim.api.nvim_create_buf(false, true)
    local before_notifs = #harness.notifications
    agent.toggle_or_insert(nil, { buf = scratch_buf, line1 = 1, line2 = 2, bufname = "", buftype = "nofile" })
    assert(standalone.by_tab[tab] == nil, "invalid visual selection does not spawn standalone agent")
    assert(has_notification(harness.notifications, "no file reference for this selection", vim.log.levels.WARN) and #harness.notifications > before_notifs, "warns on invalid selection")

    -- First visual selection spawns standalone agent, focuses it, and pastes bare link with no submit byte.
    local expected_first = ("[sample.lua:1-3](%s:1-3)"):format(normalized_path)
    agent.toggle_or_insert(nil, { buf = file_buf, line1 = 1, line2 = 3, bufname = vim.api.nvim_buf_get_name(file_buf), buftype = "" })
    local host = standalone.by_tab[tab]
    assert(host ~= nil and agent.is_open(host), "visual selection opens standalone agent")
    assert(vim.api.nvim_get_current_win() == host.agent.win, "visual selection focuses standalone agent window")
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function()
        return read_bytes(harness.capture_file):find("\27[200~" .. expected_first .. "\27[201~", 1, true) ~= nil
    end), "first visual selection pasted link: " .. read_bytes(harness.capture_file))
    vim.wait(60, function() return false end)
    local after_first = read_bytes(harness.capture_file)
    assert(after_first == "\27[200~" .. expected_first .. "\27[201~", "first visual selection wrote zero submit bytes: " .. vim.inspect(after_first))

    -- Invalid selection while open warns and does NOT hide the open agent.
    agent.toggle_or_insert(nil, { buf = scratch_buf, line1 = 1, line2 = 1, bufname = "", buftype = "nofile" })
    assert(agent.is_open(host), "invalid visual selection does not hide open agent")

    -- Second visual selection while live keeps panel open and appends with leading space.
    local expected_second = (" [sample.lua:4](%s:4)"):format(normalized_path)
    agent.toggle_or_insert(nil, { buf = file_buf, line1 = 4, line2 = 4, bufname = vim.api.nvim_buf_get_name(file_buf), buftype = "" })
    vim.cmd("stopinsert")
    assert(agent.is_open(host), "second visual selection keeps panel open")
    assert(vim.wait(2000, function()
        return read_bytes(harness.capture_file):find("\27[200~" .. expected_second .. "\27[201~", 1, true) ~= nil
    end), "second visual selection appended with leading space: " .. read_bytes(harness.capture_file))
    vim.wait(60, function() return false end)
    local after_second = read_bytes(harness.capture_file)
    assert(
        after_second == "\27[200~" .. expected_first .. "\27[201~\27[200~" .. expected_second .. "\27[201~",
        "second visual selection wrote zero submit bytes: " .. vim.inspect(after_second)
    )

    pcall(vim.api.nvim_buf_delete, scratch_buf, { force = true })
    standalone.close_tab(tab)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(dir, "rf")
end

local function test_review_session_takes_precedence_and_inserts_stream_reference(harness)
    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = create_temp_dir()
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review ~= nil and review.view.pr ~= nil and review.stream ~= nil and review.stream.layout ~= nil
    end), "review session started")

    assert(agent.find_target_for_current(true) == review, "review session takes precedence over standalone host")
    assert(standalone.by_tab[review.tab] == nil, "review tab never creates a standalone host")

    -- Find a commentable code line in the stream layout.
    local target_line = nil
    for line_num, row_target in pairs(review.stream.layout.targets) do
        if type(row_target) == "table" and type(row_target.path) == "string" and type(row_target.line) == "number" then
            target_line = line_num
            break
        end
    end
    assert(target_line ~= nil, "stream has a line target")

    local bytes_before = #read_bytes(harness.capture_file)
    agent.toggle_or_insert(nil, {
        buf = review.stream.buffers.main,
        line1 = target_line,
        line2 = target_line,
        bufname = vim.api.nvim_buf_get_name(review.stream.buffers.main),
        buftype = "nofile",
    })
    assert(vim.wait(3000, function() return agent.is_open(review) end), "visual selection on stream opens review agent")
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function() return #read_bytes(harness.capture_file) > bytes_before end), "stream reference pasted into review agent")
    local appended = read_bytes(harness.capture_file):sub(bytes_before + 1)
    assert(appended:find("\27[200~[README.md:", 1, true) ~= nil, "stream reference pasted README link: " .. appended)
    assert(appended:sub(-6) == "\27[201~", "stream visual insert sends no trailing submit byte: " .. vim.inspect(appended))

    local review_agent_job = review.agent.job
    session.close_current()
    assert(vim.fn.jobwait({ review_agent_job }, 3000)[1] ~= -1, "session.close_current stops review agent job")
    vim.fn.delete(worktree, "rf")
end

local function test_end_to_end_leader_a_normal_and_visual_keys_outside_and_inside_review(harness)
    local dir = create_temp_dir()
    local file_path = dir .. "/chat.lua"
    vim.fn.writefile({ "alpha", "beta", "gamma", "delta" }, file_path)

    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(dir))
    vim.cmd("edit " .. vim.fn.fnameescape(file_path))
    local file_win = vim.api.nvim_get_current_win()
    local file_buf = vim.api.nvim_get_current_buf()
    local normalized_path = vim.fs.normalize(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(file_buf), ":p"))
    local leader_a = vim.api.nvim_replace_termcodes("<leader>A", true, false, true)

    -- Real Normal <leader>A toggles standalone agent open and hidden.
    vim.api.nvim_feedkeys(leader_a, "xt", false)
    local host = standalone.by_tab[tab]
    assert(host ~= nil and agent.is_open(host), "Normal <leader>A opens standalone agent")
    vim.cmd("stopinsert")
    vim.api.nvim_feedkeys(leader_a, "xt", false)
    assert(not agent.is_open(host) and agent.has_live_agent(host), "Normal <leader>A inside standalone agent hides it")

    -- Real Visual Vjj<leader>A reopens standalone agent and pastes link with leading space (already live) and zero submit bytes.
    vim.api.nvim_set_current_win(file_win)
    local bytes_before = #read_bytes(harness.capture_file)
    vim.api.nvim_win_set_cursor(file_win, { 1, 0 })
    vim.api.nvim_feedkeys("Vjj" .. leader_a, "xt", false)
    assert(agent.is_open(host), "Visual <leader>A opens standalone agent")
    vim.cmd("stopinsert")
    local expected_first = (" [chat.lua:1-3](%s:1-3)"):format(normalized_path)
    assert(vim.wait(2000, function()
        return read_bytes(harness.capture_file):sub(bytes_before + 1):find("\27[200~" .. expected_first .. "\27[201~", 1, true) ~= nil
    end), "Visual Vjj<leader>A pasted link: " .. read_bytes(harness.capture_file):sub(bytes_before + 1))
    vim.wait(60, function() return false end)
    assert(
        read_bytes(harness.capture_file):sub(bytes_before + 1) == "\27[200~" .. expected_first .. "\27[201~",
        "Visual Vjj<leader>A wrote zero submit bytes"
    )

    -- Second real Visual V<leader>A leaves panel open and appends another reference.
    vim.api.nvim_set_current_win(file_win)
    local bytes_before_second = #read_bytes(harness.capture_file)
    vim.api.nvim_win_set_cursor(file_win, { 4, 0 })
    vim.api.nvim_feedkeys("V" .. leader_a, "xt", false)
    assert(agent.is_open(host), "second Visual <leader>A leaves standalone panel open")
    vim.cmd("stopinsert")
    local expected_second = (" [chat.lua:4](%s:4)"):format(normalized_path)
    assert(vim.wait(2000, function()
        return read_bytes(harness.capture_file):sub(bytes_before_second + 1) == "\27[200~" .. expected_second .. "\27[201~"
    end), "second Visual V<leader>A appended link: " .. read_bytes(harness.capture_file):sub(bytes_before_second + 1))

    standalone.close_tab(tab)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(dir, "rf")

    -- Real Visual <leader>A on a review stream buffer pastes stream reference without hiding.
    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = create_temp_dir()
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review ~= nil and review.view.pr ~= nil and review.stream ~= nil and review.stream.layout ~= nil
    end), "review session started for visual key test")
    local stream_win = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    local target_line = nil
    for line_num, row_target in pairs(review.stream.layout.targets) do
        if type(row_target) == "table" and type(row_target.line) == "number" then
            target_line = line_num
            break
        end
    end
    assert(stream_win ~= nil and target_line ~= nil, "stream window and target line available")
    vim.api.nvim_set_current_win(stream_win)
    vim.api.nvim_win_set_cursor(stream_win, { target_line, 0 })
    local review_bytes_before = #read_bytes(harness.capture_file)
    vim.api.nvim_feedkeys("V" .. leader_a, "xt", false)
    assert(vim.wait(3000, function() return agent.is_open(review) end), "Visual <leader>A in stream opens review agent")
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function()
        return #read_bytes(harness.capture_file) > review_bytes_before
    end), "Visual <leader>A in stream pasted reference")
    local review_paste = read_bytes(harness.capture_file):sub(review_bytes_before + 1)
    assert(review_paste:find("\27[200~[README.md:", 1, true) ~= nil and review_paste:sub(-6) == "\27[201~", "stream visual <leader>A paste: " .. vim.inspect(review_paste))
    session.close_current()
    vim.fn.delete(worktree, "rf")
end

local harness = setup_harness()
test_standalone_toggle_launches_clean_env_isolates_session_and_hides_without_quitting(harness)
test_per_tab_isolation_tabclose_cleanup_and_tcd_respawn(harness)
test_standalone_breakout_tab_toggle_and_hidden_tabclose_cleanup()
test_visual_selection_insert_in_standalone_tab_and_invalid_buffer_warning(harness)
test_review_session_takes_precedence_and_inserts_stream_reference(harness)
test_end_to_end_leader_a_normal_and_visual_keys_outside_and_inside_review(harness)

vim.fn.delete(harness.scratch, "rf")
print("agent_standalone_spec: ok")
