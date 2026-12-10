-- Visual code-range reference insertion specs in standalone and review tabs.
local function find_stream_target_line(review)
    for line_number, row_target in pairs(review.stream.layout.targets) do
        if type(row_target) == "table" and type(row_target.path) == "string" and type(row_target.line) == "number" then
            return line_number
        end
    end
    return nil
end

local function open_review_fixture(context)
    context.view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = context.harness.create_temp_directory()
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")
    context.session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = context.session.current()
    assert(vim.wait(3000, function()
        return review ~= nil and review.view.pr ~= nil and review.stream ~= nil and review.stream.layout ~= nil
    end), "review session started")
    return review, worktree
end

local function open_temp_file_tab(harness, filename, lines)
    local directory = harness.create_temp_directory()
    local file_path = directory .. "/" .. filename
    vim.fn.writefile(lines, file_path)
    vim.cmd("tabnew")
    local tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.tcd(vim.fn.fnameescape(directory))
    vim.cmd("edit " .. vim.fn.fnameescape(file_path))
    local file_window = vim.api.nvim_get_current_win()
    local file_buffer = vim.api.nvim_get_current_buf()
    local normalized_path = vim.fs.normalize(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(file_buffer), ":p"))
    return directory, tab, file_window, file_buffer, normalized_path
end

local function test_visual_selection_inserts_into_standalone_and_warns_on_scratch(context)
    local harness = context.harness
    local directory, tab, file_window, file_buffer, normalized_path = open_temp_file_tab(harness, "sample.lua", { "line1", "line2", "line3", "line4" })
    local leader_a = vim.api.nvim_replace_termcodes("<leader>A", true, false, true)

    -- Real Visual <leader>A on an unnamed buffer exits Visual mode and warns.
    local unnamed_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(unnamed_buffer, 0, -1, false, { "scratch1", "scratch2" })
    vim.api.nvim_win_set_buf(file_window, unnamed_buffer)
    local notification_count_before = #context.state.notifications
    vim.api.nvim_feedkeys("Vj" .. leader_a, "xt", false)
    assert(vim.fn.mode(1) == "n" and context.standalone.by_tab[tab] == nil, "unnamed Visual <leader>A exits Visual without spawning")
    assert(
        harness.has_notification(context.state.notifications, "no file reference for this selection", vim.log.levels.WARN)
            and #context.state.notifications > notification_count_before,
        "warns on unnamed buffer visual selection"
    )

    -- First visual selection spawns standalone agent, focuses it, and pastes.
    local expected_first = ("[sample.lua:1-3](%s:1-3)"):format(normalized_path)
    local bytes_before = #harness.read_bytes(context.state.capture_file)
    context.agent.toggle_or_insert(nil, { buf = file_buffer, line1 = 1, line2 = 3, bufname = vim.api.nvim_buf_get_name(file_buffer), buftype = "" })
    local host = context.standalone.by_tab[tab]
    assert(host ~= nil and context.agent.is_open(host) and vim.api.nvim_get_current_win() == host.agent.win, "focuses agent")
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function()
        return harness.read_bytes(context.state.capture_file):sub(bytes_before + 1) == "\27[200~" .. expected_first .. "\27[201~"
    end), "first visual selection pasted link with zero submit bytes")

    -- Scratch selection while open warns without hiding the agent.
    context.agent.toggle_or_insert(nil, { buf = unnamed_buffer, line1 = 1, line2 = 1, bufname = "", buftype = "nofile" })
    assert(context.agent.is_open(host), "invalid visual selection does not hide open agent")

    pcall(vim.api.nvim_buf_delete, unnamed_buffer, { force = true })
    context.standalone.close_tab(tab)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(directory, "rf")
end

local function test_end_to_end_leader_a_keys_toggle_and_insert_in_standalone_tab(context)
    local harness = context.harness
    local directory, tab, file_window, _, normalized_path = open_temp_file_tab(harness, "chat.lua", { "alpha", "beta", "gamma", "delta" })
    local leader_a = vim.api.nvim_replace_termcodes("<leader>A", true, false, true)

    vim.api.nvim_feedkeys(leader_a, "xt", false)
    local host = context.standalone.by_tab[tab]
    assert(host ~= nil and context.agent.is_open(host), "Normal <leader>A opens standalone agent")
    vim.cmd("stopinsert")
    vim.api.nvim_feedkeys(leader_a, "xt", false)
    assert(not context.agent.is_open(host) and context.agent.has_live_agent(host), "Normal <leader>A hides standalone agent")

    -- Visual Vjj<leader>A reopens the live agent and appends with a space.
    vim.api.nvim_set_current_win(file_window)
    local bytes_before = #harness.read_bytes(context.state.capture_file)
    vim.api.nvim_win_set_cursor(file_window, { 1, 0 })
    vim.api.nvim_feedkeys("Vjj" .. leader_a, "xt", false)
    assert(context.agent.is_open(host), "Visual <leader>A opens standalone agent")
    vim.cmd("stopinsert")
    local expected_first = (" [chat.lua:1-3](%s:1-3)"):format(normalized_path)
    assert(vim.wait(2000, function()
        return harness.read_bytes(context.state.capture_file):sub(bytes_before + 1) == "\27[200~" .. expected_first .. "\27[201~"
    end), "Visual Vjj<leader>A pasted link with zero submit bytes")

    -- Second Visual V<leader>A leaves the panel open and appends another link.
    vim.api.nvim_set_current_win(file_window)
    local bytes_before_second = #harness.read_bytes(context.state.capture_file)
    vim.api.nvim_win_set_cursor(file_window, { 4, 0 })
    vim.api.nvim_feedkeys("V" .. leader_a, "xt", false)
    assert(context.agent.is_open(host), "second Visual <leader>A leaves panel open")
    vim.cmd("stopinsert")
    local expected_second = (" [chat.lua:4](%s:4)"):format(normalized_path)
    assert(vim.wait(2000, function()
        return harness.read_bytes(context.state.capture_file):sub(bytes_before_second + 1) == "\27[200~" .. expected_second .. "\27[201~"
    end), "second Visual V<leader>A appended link with zero submit bytes")

    context.standalone.close_tab(tab)
    pcall(vim.cmd, "tabclose!")
    vim.fn.delete(directory, "rf")
end

local function test_review_session_precedence_stream_insert_and_panel_warning(context)
    local harness = context.harness
    local review, worktree = open_review_fixture(context)
    assert(context.agent.find_target_for_current(true) == review, "review session takes precedence")
    assert(context.standalone.by_tab[review.tab] == nil, "review tab never creates standalone host")

    -- Real Visual <leader>A in the review panel exits Visual and warns.
    local leader_a = vim.api.nvim_replace_termcodes("<leader>A", true, false, true)
    vim.api.nvim_set_current_win(review.panel.win)
    local notification_count_before = #context.state.notifications
    vim.api.nvim_feedkeys("V" .. leader_a, "xt", false)
    assert(vim.fn.mode(1) == "n", "Visual <leader>A on panel exits Visual mode")
    assert(not context.agent.is_open(review), "Visual <leader>A on panel does not open agent")
    assert(
        harness.has_notification(context.state.notifications, "no file reference for this selection", vim.log.levels.WARN)
            and #context.state.notifications > notification_count_before,
        "Visual <leader>A on panel emits warning"
    )

    -- Real Visual <leader>A in the diff stream opens review agent and pastes.
    local stream_window = vim.fn.win_findbuf(review.stream.buffers.main)[1]
    local target_line = find_stream_target_line(review)
    assert(stream_window ~= nil and target_line ~= nil, "stream window and target line exist")
    vim.api.nvim_set_current_win(stream_window)
    vim.api.nvim_win_set_cursor(stream_window, { target_line, 0 })
    local bytes_before = #harness.read_bytes(context.state.capture_file)
    vim.api.nvim_feedkeys("V" .. leader_a, "xt", false)
    assert(vim.wait(3000, function() return context.agent.is_open(review) end), "stream Visual <leader>A opens review agent")
    vim.cmd("stopinsert")
    assert(vim.wait(2000, function() return #harness.read_bytes(context.state.capture_file) > bytes_before end), "stream link pasted")
    local pasted = harness.read_bytes(context.state.capture_file):sub(bytes_before + 1)
    assert(pasted:find("\27[200~[README.md:", 1, true) ~= nil and pasted:sub(-6) == "\27[201~", "stream paste has zero submit bytes")

    -- Real Visual <leader>A in the panel while agent is open keeps it open.
    vim.api.nvim_set_current_win(review.panel.win)
    vim.api.nvim_feedkeys("V" .. leader_a, "xt", false)
    assert(vim.fn.mode(1) == "n" and context.agent.is_open(review), "panel Visual <leader>A keeps open review agent open")

    local review_agent_job = review.agent.job
    context.session.close_current()
    assert(vim.fn.jobwait({ review_agent_job }, 3000)[1] ~= -1, "session.close_current stops review agent job")
    vim.fn.delete(worktree, "rf")
end

return function(context)
    test_visual_selection_inserts_into_standalone_and_warns_on_scratch(context)
    test_end_to_end_leader_a_keys_toggle_and_insert_in_standalone_tab(context)
    test_review_session_precedence_stream_insert_and_panel_warning(context)
end
