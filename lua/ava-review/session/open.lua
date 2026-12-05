-- Open-PR listing and pull-request checkout/tab-reuse commands attached onto `ava-review.session`.
local crash = require("ava-review.session.crash")
local session_core = require("ava-review.session.core")

local M = {}

local function ava_review()
    return require("ava-review")
end

local function collect_open_tab_numbers(session_module, repo)
    local open_numbers = {}
    local target_repo = type(repo) == "string" and repo ~= "" and repo:lower() or nil
    for tab, existing in pairs(session_module.by_tab) do
        if vim.api.nvim_tabpage_is_valid(tab) and type(existing.number) == "number" then
            local existing_repo = type(existing.repo) == "string" and existing.repo:lower() or nil
            local is_same_repo = not target_repo or existing_repo == target_repo
            if is_same_repo then
                open_numbers[existing.number] = true
            end
        end
    end
    return open_numbers
end

local function on_prs_cli_exit(result, on_result, on_error, options, on_retry)
    if type(options.is_active) == "function" and not options.is_active() then
        return
    end
    if result.code ~= 0 then
        local auth = require("ava-review.auth")
        if auth.is_cli_auth_error(result) then
            return auth.prompt_and_resume({
                is_background = false,
                on_authenticated = function()
                    if type(options.on_reopen) == "function" then
                        options.on_reopen()
                    else
                        on_retry()
                    end
                end,
                on_cancel = function()
                    on_error("GitHub authentication is required to list pull requests")
                end,
            })
        end
        local stderr = crash.build_clean_text_from_raw(result.stderr)
        return on_error(stderr ~= "" and stderr or "failed to list open pull requests")
    end
    local is_decoded, prs = pcall(vim.json.decode, result.stdout or "")
    if not is_decoded or not vim.islist(prs) then
        return on_error("failed to parse open pull requests response")
    end
    on_result(prs)
end

local function list_open_prs_from_cli(on_result, on_error, options)
    options = options or {}
    local binary_path = ava_review().binary_path()
    if vim.fn.executable(binary_path) ~= 1 then
        return on_error("ava-review binary is missing; run :Lazy build ava-review.nvim")
    end
    local args = { binary_path, "prs" }
    if type(options.repo) == "string" and options.repo ~= "" then
        vim.list_extend(args, { "--repo", options.repo })
    end
    local is_started, start_error = pcall(
        vim.system,
        args,
        { cwd = vim.fn.getcwd(), text = true },
        vim.schedule_wrap(function(result)
            on_prs_cli_exit(result, on_result, on_error, options, function()
                list_open_prs_from_cli(on_result, on_error, options)
            end)
        end)
    )
    if not is_started then
        on_error(crash.build_clean_text_from_raw(start_error))
    end
end

local function build_checkout_args(number, repo)
    local config = ava_review().config
    local args = { ava_review().binary_path(), "checkout", "--pr", tostring(number) }
    if repo then
        vim.list_extend(args, { "--repo", repo })
    end
    if config.worktree_cmd then
        vim.list_extend(args, { "--worktree-cmd", config.worktree_cmd })
    end
    return args
end

local function parse_checkout_output(stdout)
    local info, last_line_or_error = session_core.parse_last_json_line(stdout, "checkout")
    if not info then
        return nil, last_line_or_error
    end
    if not info.worktree or not info.repo then
        return nil, "unexpected checkout output: " .. last_line_or_error
    end
    return info
end

local pending_by_key = {}

local function build_pending_key(number, repo)
    local repo_part = type(repo) == "string" and repo:lower() or ""
    return repo_part .. "#" .. tostring(number)
end

local function close_tab_if_not_last(tab)
    if vim.api.nvim_tabpage_is_valid(tab) and #vim.api.nvim_list_tabpages() > 1 then
        vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(tab))
    end
end

local function cancel_pending_checkout(pending)
    if not pending then
        return
    end
    if pending.pending_key and pending_by_key[pending.pending_key] == pending then
        pending_by_key[pending.pending_key] = nil
    end
    pending.is_canceled = true
    local process = pending.process
    pending.process = nil
    if type(process) == "table" and type(process.kill) == "function" then
        pcall(process.kill, process, 15)
    end
    require("ava-review.views.loading").close(pending)
end

local function cancel_closed_pending_tabs()
    for _, pending in pairs(pending_by_key) do
        if not vim.api.nvim_tabpage_is_valid(pending.tab) then
            cancel_pending_checkout(pending)
        end
    end
end

local function register_pending_tab_close_autocmd()
    local augroup = vim.api.nvim_create_augroup("ava-review-pending-open", { clear = true })
    vim.api.nvim_create_autocmd("TabClosed", {
        group = augroup,
        callback = cancel_closed_pending_tabs,
    })
end

local function does_session_match_pr(existing, number, repo)
    if existing.number ~= number then
        return false
    end
    return not repo or (type(existing.repo) == "string" and existing.repo:lower() == repo:lower())
end

local function find_existing_tab(session_module, number, repo)
    local current_tab = vim.api.nvim_get_current_tabpage()
    local current_session = session_module.by_tab[current_tab]
    if current_session and vim.api.nvim_tabpage_is_valid(current_tab) and does_session_match_pr(current_session, number, repo) then
        return current_tab
    end
    for tab, existing in pairs(session_module.by_tab) do
        if vim.api.nvim_tabpage_is_valid(tab) and does_session_match_pr(existing, number, repo) then
            return tab
        end
    end
    for _, pending in pairs(pending_by_key) do
        if not vim.api.nvim_tabpage_is_valid(pending.tab) then
            cancel_pending_checkout(pending)
        elseif pending.number == number then
            local is_same_repo = not repo or not pending.repo or pending.repo:lower() == repo:lower()
            if is_same_repo then
                return pending.tab
            end
        end
    end
    return nil
end

local function is_pending_buf_key_taken(session, candidate)
    for _, pending in pairs(pending_by_key) do
        if pending ~= session and vim.api.nvim_tabpage_is_valid(pending.tab) then
            local pending_key = pending.buf_key_value
                or (type(pending.number) == "number" and tostring(pending.number) or nil)
            if pending_key == candidate then
                return true
            end
        end
    end
    return false
end

local function has_pending_tab(tab)
    for _, pending in pairs(pending_by_key) do
        if pending.tab == tab then
            return true
        end
    end
    return false
end

local function close_pending_tab(tab)
    for _, pending in pairs(pending_by_key) do
        if pending.tab == tab then
            cancel_pending_checkout(pending)
            close_tab_if_not_last(tab)
            return true
        end
    end
    return false
end

local function create_stderr_collector(pending_key, pending_session)
    local stderr_chunks = {}
    local stderr_pending = ""
    local loading = require("ava-review.views.loading")
    local function on_stderr(_, data)
        if type(data) ~= "string" or data == "" then
            return
        end
        stderr_chunks[#stderr_chunks + 1] = data
        local combined = stderr_pending .. data
        local latest_line
        for line in combined:gmatch("[^\r\n]+") do
            local clean_line = crash.build_clean_text_from_raw(line)
            if clean_line ~= "" then
                latest_line = clean_line
            end
        end
        stderr_pending = combined:match("[\r\n]$") and "" or (combined:match("[^\r\n]*$") or "")
        if latest_line then
            vim.schedule(function()
                if pending_by_key[pending_key] == pending_session then
                    loading.update(pending_session, { detail = latest_line })
                end
            end)
        end
    end
    return stderr_chunks, on_stderr
end

local open_pull_request

local function on_checkout_exit(session_module, pending_key, number, repo, pending_session, stderr_chunks, result)
    local loading = require("ava-review.views.loading")
    local was_active = pending_by_key[pending_key] == pending_session
    if was_active then
        pending_by_key[pending_key] = nil
    end
    pending_session.process = nil
    if pending_session.is_canceled or not was_active or not vim.api.nvim_tabpage_is_valid(pending_session.tab) then
        return loading.close(pending_session)
    end
    if result.code ~= 0 then
        local raw_stderr = #stderr_chunks > 0 and table.concat(stderr_chunks) or (result.stderr or "")
        local stderr = vim.trim(raw_stderr)
        loading.close(pending_session)
        close_tab_if_not_last(pending_session.tab)
        local auth = require("ava-review.auth")
        if auth.is_cli_auth_error(result) then
            return auth.prompt_and_resume({
                is_background = false,
                on_authenticated = function()
                    open_pull_request(session_module, number, repo)
                end,
            })
        end
        return ava_review().error(stderr ~= "" and stderr or "checkout failed")
    end
    local info, parse_error = session_module.parse_checkout(result.stdout)
    if not info then
        loading.close(pending_session)
        close_tab_if_not_last(pending_session.tab)
        return ava_review().error(parse_error)
    end
    session_module.start(info, pending_session)
end

open_pull_request = function(session_module, number, repo)
    local existing_tab = find_existing_tab(session_module, number, repo)
    if existing_tab then
        return vim.api.nvim_set_current_tabpage(existing_tab)
    end
    local binary_path = ava_review().binary_path()
    if vim.fn.executable(binary_path) ~= 1 then
        local clean_binary_path = crash.build_clean_text_from_raw(binary_path)
        return ava_review().error(("ava-review binary not found at %s; run :Lazy build ava-review.nvim"):format(clean_binary_path))
    end
    ava_review().define_highlights()
    register_pending_tab_close_autocmd()
    require("ava-review.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local tab = vim.api.nvim_get_current_tabpage()
    local initial_buffer = vim.api.nvim_get_current_buf()
    local pending_key = build_pending_key(number, repo)
    local pending_session = { number = number, repo = repo, tab = tab, pending_key = pending_key }
    pending_by_key[pending_key] = pending_session
    require("ava-review.views.loading").open(pending_session, {
        number = number,
        stage = 1,
        detail = ("Looking up pull request #%d..."):format(number),
    })
    session_core.wipe_clean_unnamed_buffer(initial_buffer)
    local stderr_chunks, on_stderr = create_stderr_collector(pending_key, pending_session)
    local is_started, process_or_error = pcall(
        vim.system,
        session_module.checkout_args(number, repo),
        { cwd = vim.fn.getcwd(), text = true, stderr = on_stderr },
        vim.schedule_wrap(function(result)
            on_checkout_exit(session_module, pending_key, number, repo, pending_session, stderr_chunks, result)
        end)
    )
    if not is_started then
        cancel_pending_checkout(pending_session)
        close_tab_if_not_last(tab)
        local clean_error = crash.build_clean_text_from_raw(process_or_error)
        return ava_review().error(clean_error ~= "" and clean_error or "failed to start checkout")
    end
    pending_session.process = process_or_error
end

local function attach_pending_helpers(session_module)
    --- Returns a lookup set (`{ [pr_number] = true }`) of PR numbers open in
    --- valid tabs, optionally scoped to `repo`, for marking open PRs in pickers.
    session_module.open_tab_numbers = function(repo)
        return collect_open_tab_numbers(session_module, repo)
    end

    --- Returns whether `tab` currently hosts an in-flight `:AvaReview open` checkout
    --- loading screen, used by command context and palette filtering.
    session_module.has_pending_tab = has_pending_tab

    --- Cancels any pending checkout on `tab` and closes the tab when other
    --- tabpages exist, returning whether a pending checkout was closed.
    session_module.close_pending_tab = close_pending_tab

    --- Returns whether another valid pending checkout tab already uses
    --- `candidate` as its buffer-name key. Called by `ava-review.session.buf_key`.
    session_module.is_pending_buf_key_taken = is_pending_buf_key_taken

    --- Cancels pending checkout processes whose loading tab has been closed.
    --- Called by `ava-review.session.forget_closed_tabs` and `TabClosed`.
    session_module.cancel_closed_pending_tabs = cancel_closed_pending_tabs
end

--- Attaches PR listing, checkout argument building/parsing, and `:AvaReview open`
--- handlers onto `session_module`.
function M.attach(session_module)
    attach_pending_helpers(session_module)

    --- Runs `ava-review prs` asynchronously and passes the decoded pull request
    --- list to `on_result(prs)` or an error message to `on_error(message)`,
    --- prompting interactive GitHub auth and retrying when needed.
    session_module.list_open_prs = list_open_prs_from_cli

    --- Builds the argv list for `ava-review checkout --pr <number>`, including
    --- optional `--repo` and configured `--worktree-cmd` flags.
    session_module.checkout_args = build_checkout_args

    --- Parses the final non-empty JSON line from `ava-review checkout` stdout
    --- and returns the checkout info table, or `nil, error_message` on invalid
    --- output.
    session_module.parse_checkout = parse_checkout_output

    --- `:AvaReview open <number> [repo]`: focuses an existing tab for pull request
    --- `number` or checks it out asynchronously in a new review tab.
    session_module.open = function(number, repo)
        return open_pull_request(session_module, number, repo)
    end
end

return M
