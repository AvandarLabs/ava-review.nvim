-- `:AvaReview local [comparison]` probe, canonical worktree tab reuse, and local/PR dispatch.
local session_core = require("ava-review.session.core")
local crash = require("ava-review.session.crash")

local M = {}

local function ava_review()
    return require("ava-review")
end

local function canonical_path(path)
    if type(path) ~= "string" or path == "" then
        return ""
    end
    local resolved = vim.uv.fs_realpath(path) or vim.fn.fnamemodify(path, ":p")
    return resolved:gsub("/+$", "")
end

local function build_local_probe_args(base_ref, is_base_ref)
    local args = { ava_review().binary_path(), "local" }
    if type(base_ref) == "string" and vim.trim(base_ref) ~= "" then
        local comparison = vim.trim(base_ref)
        if not is_base_ref and (comparison == "." or comparison == "working" or comparison == "staged") then
            vim.list_extend(args, { "--no-pr", "--comparison", comparison })
        else
            if comparison == "working" or comparison == "staged" then
                comparison = "refs/heads/" .. comparison
            end
            vim.list_extend(args, { "--base", comparison })
        end
    end
    return args
end

local function parse_local_output(stdout)
    local info, last_line_or_error = session_core.parse_last_json_line(stdout, "local")
    if not info then
        return nil, last_line_or_error
    end
    if type(info.worktree) ~= "string" then
        return nil, "unexpected local output: " .. last_line_or_error
    end
    if info.mode ~= "pr" and info.mode ~= "local" then
        return nil, "unexpected local mode: " .. tostring(info.mode)
    end
    return info
end

local function find_tab_for_worktree(session_module, worktree)
    local target = canonical_path(worktree)
    local current_tab = vim.api.nvim_get_current_tabpage()
    local current_session = session_module.by_tab[current_tab]
    if current_session and vim.api.nvim_tabpage_is_valid(current_tab) and canonical_path(current_session.worktree) == target then
        return current_tab, current_session
    end
    for tab, existing in pairs(session_module.by_tab) do
        if vim.api.nvim_tabpage_is_valid(tab) and canonical_path(existing.worktree) == target then
            return tab, existing
        end
    end
    return nil, nil
end

local function is_matching_session(existing, info)
    if info.mode == "pr" then
        return existing.number == info.number
    end
    local context = existing.view and existing.view.localContext
    local existing_comparison = (context and (context.comparison or context.baseRef)) or existing.comparison or existing.base_ref
    return existing.mode == "local" and existing_comparison == (info.comparison or info.baseRef)
end

local function build_mismatch_notice(existing, info)
    local current_label = existing.number and ("PR #" .. tostring(existing.number))
        or ("local review vs " .. tostring(existing.comparison or existing.base_ref or "base"))
    local requested_label = info.mode == "pr" and ("PR #" .. tostring(info.number))
        or ("local review vs " .. tostring(info.comparison or info.baseRef or "base"))
    return ("this worktree is already open as %s (requested %s); run :AvaReview close to switch"):format(
        current_label,
        requested_label
    )
end

local function open_from_local_probe_result(session_module, info)
    local existing_tab, existing_session = find_tab_for_worktree(session_module, info.worktree)
    if existing_tab then
        vim.api.nvim_set_current_tabpage(existing_tab)
        if not is_matching_session(existing_session, info) then
            ava_review().info(build_mismatch_notice(existing_session, info))
        end
        return
    end
    if info.mode == "pr" then
        return session_module.start(info)
    end
    return session_module.start_local(info)
end

local function open_local_worktree(session_module, base_ref, is_base_ref)
    local binary_path = ava_review().binary_path()
    if vim.fn.executable(binary_path) ~= 1 then
        local clean_binary_path = crash.build_clean_text_from_raw(binary_path)
        return ava_review().error(("ava-review binary not found at %s; run :Lazy build ava-review.nvim"):format(clean_binary_path))
    end
    local is_started, start_error = pcall(
        vim.system,
        build_local_probe_args(base_ref, is_base_ref),
        { cwd = vim.fn.getcwd(), text = true },
        vim.schedule_wrap(function(result)
            if result.code ~= 0 then
                local auth = require("ava-review.auth")
                if auth.is_cli_auth_error(result) then
                    return auth.prompt_and_resume({
                        is_background = false,
                        on_authenticated = function()
                            open_local_worktree(session_module, base_ref, is_base_ref)
                        end,
                    })
                end
                local stderr = crash.build_clean_text_from_raw(result.stderr)
                return ava_review().error(stderr ~= "" and stderr or "failed to inspect current worktree")
            end
            local info, parse_error = parse_local_output(result.stdout)
            if not info then
                return ava_review().error(parse_error)
            end
            open_from_local_probe_result(session_module, info)
        end)
    )
    if not is_started then
        local clean_error = crash.build_clean_text_from_raw(start_error)
        ava_review().error(clean_error ~= "" and clean_error or "failed to inspect current worktree")
    end
end

local function start_local_session(info, hooks)
    ava_review().define_highlights()
    hooks.setup_session_autocmds()
    require("ava-review.session.clone").with_internal_tabnew(function()
        vim.cmd("tabnew")
    end)
    local tab = vim.api.nvim_get_current_tabpage()
    local placeholder_buffer = vim.api.nvim_get_current_buf()
    local core = session_core.create_core({
        mode = "local",
        worktree = info.worktree,
        branch = info.branch,
        base_ref = info.baseRef,
        comparison = info.comparison,
        repo = info.repo,
        view = {
            localContext = {
                branch = info.branch,
                baseRef = info.baseRef,
                baseSha = info.baseSha,
                comparison = info.comparison,
                scopeKind = info.scopeKind,
                repo = info.repo,
            },
        },
    })
    local session = session_core.create_tab_session(core, tab, {
        placeholder_buf = placeholder_buffer,
    })
    local is_tcd_ok, tcd_error = pcall(vim.cmd.tcd, vim.fn.fnameescape(info.worktree))
    if not is_tcd_ok then
        hooks.forget(session)
        return ava_review().error("could not enter worktree: " .. crash.build_clean_text_from_raw(tcd_error))
    end
    require("ava-review.views.diff").attach(session)
    require("ava-review.views.layout").attach(session)
    local is_opened, open_error = pcall(require("ava-review.views.panel").open, session)
    if not is_opened then
        hooks.forget(session)
        return ava_review().error("could not open the panel: " .. tostring(open_error))
    end
    hooks.spawn_engine(session)
end

local default_comparisons = {}

--- Prefetches the current checkout's default without blocking the palette.
function M.prefetch_default_comparison()
    local directory = vim.fn.getcwd()
    if default_comparisons[directory] ~= nil then
        return
    end
    default_comparisons[directory] = ""
    pcall(vim.system, { ava_review().binary_path(), "local", "--no-pr" }, {
        cwd = directory, text = true, timeout = 3000,
    }, vim.schedule_wrap(function(result)
        local info = result.code == 0 and parse_local_output(result.stdout)
        default_comparisons[directory] = info and info.comparison or ""
    end))
end

--- Returns the engine's cached default, or empty while it is loading.
function M.default_comparison()
    M.prefetch_default_comparison()
    return default_comparisons[vim.fn.getcwd()] or ""
end

--- Transitions an unlinked local `session` in-place when `pr` is linked.
function M.upgrade_local_session_to_pr(session, pr)
    session.mode = "pr"
    session.number = pr.number
    if type(pr.owner) == "string" and type(pr.repo) == "string" then
        session.repo = pr.owner .. "/" .. pr.repo
    end
    local title = type(pr.title) == "string" and pr.title or ""
    local suffix = title ~= "" and (": " .. crash.build_clean_text_from_raw(title)) or ""
    if #vim.api.nvim_list_uis() > 0 then
        pcall(vim.cmd, "redrawstatus!")
    end
    ava_review().info(("Linked to PR #%d%s"):format(pr.number, suffix))
end

--- Attaches `:AvaReview local [comparison]` helpers and `start_local` onto `session_module`.
function M.attach(session_module, hooks)
    --- Builds the argv list for `ava-review local`, appending `--base <base_ref>`
    --- when a non-empty base ref is supplied.
    session_module.local_probe_args = build_local_probe_args

    --- Parses the final non-empty JSON line from `ava-review local` stdout and
    --- returns the probe info table, or `nil, error_message` when invalid.
    session_module.parse_local_output = parse_local_output

    --- Focuses an existing review tab for `info.worktree` (notifying on mode or
    --- base mismatch) or starts a new PR or local review session from `info`.
    session_module.open_from_local_probe_result = function(info)
        return open_from_local_probe_result(session_module, info)
    end

    --- `:AvaReview local [comparison]`: probes the current worktree via `ava-review local`
    --- and opens or focuses the matching PR or local review tab.
    function session_module.open_local(base_ref, is_base_ref)
        return open_local_worktree(session_module, base_ref, is_base_ref)
    end

    --- Opens a new review tab for an unlinked local worktree described by `info`
    --- and starts its review engine.
    function session_module.start_local(info)
        return start_local_session(info, hooks)
    end
end

return M
