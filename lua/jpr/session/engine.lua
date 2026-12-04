-- Engine process spawning, protocol/version handshake, and read-only fallback.
local core_mod = require("jpr.session.core")
local crash = require("jpr.session.crash")
local progress = require("jpr.session.progress")
local rpc = require("jpr.rpc")

local M = {}

local function jpr()
    return require("jpr")
end

local function build_serve_args_from_session(session)
    if session.mode == "local" then
        local args = { jpr().binary_path(), "serve", "--local" }
        if type(session.base_ref) == "string" and session.base_ref ~= "" then
            vim.list_extend(args, { "--base", session.base_ref })
        end
        return args
    end
    return {
        jpr().binary_path(),
        "serve",
        "--pr",
        tostring(session.number),
        "--repo",
        session.repo,
    }
end

local function forget_all_tabs(target, forget)
    local tabs = core_mod.list_tabs(target)
    if #tabs == 0 then
        return forget(target)
    end
    for _, tab_session in ipairs(tabs) do
        forget(tab_session)
    end
end

local function is_target_closing(target)
    local core = core_mod.get_core(target)
    if core ~= nil then
        return core.closing == true
    end
    return target.closing == true
end

local function fail_handshake(session, client, error_message, forget)
    if session.has_restarted and session.ready then
        session.client = nil
        client:stop()
        local log_path = crash.append_crash_log(session.number, "handshake", error_message, session.branch)
        return crash.transition_to_read_only(session, "handshake", log_path, error_message)
    end
    forget_all_tabs(session, forget)
    return jpr().error(error_message)
end

local function build_handshake_error_from_result(result)
    if type(result) ~= "table" or type(result.protocolVersion) ~= "number" then
        return "invalid handshake response: missing protocolVersion"
    end
    local binary_label = crash.build_clean_text_from_raw(jpr().binary_path())
    if result.protocolVersion ~= rpc.PROTOCOL_VERSION then
        return ("protocol mismatch: the plugin speaks %d and %s speaks %d; run :Lazy build jpr-nvim"):format(
            rpc.PROTOCOL_VERSION,
            binary_label,
            result.protocolVersion
        )
    end
    if type(result.version) ~= "string" or result.version == "" then
        return ("invalid handshake response from %s: missing engine version"):format(binary_label)
    end
    if result.version ~= "test" and result.version ~= jpr().VERSION then
        return ("version mismatch: plugin is %s and %s is %s; run :Lazy build jpr-nvim"):format(
            jpr().VERSION,
            binary_label,
            crash.build_clean_text_from_raw(result.version)
        )
    end
    return nil
end

local function handshake(session_mod, session, client, forget)
    local core = core_mod.get_core(session)
    local params = { protocolVersion = rpc.PROTOCOL_VERSION, client = "jpr.nvim" }
    client:request("initialize", params, function(init_error, result)
        local active = (core and core_mod.find_preferred_tab(core)) or session
        if is_target_closing(active) or active.client ~= client then
            return
        end
        if init_error then
            if client.is_exited then
                return
            end
            local clean_message = crash.build_clean_text_from_raw(init_error.message)
            return fail_handshake(active, client, "could not start the review engine: " .. clean_message, forget)
        end
        local handshake_error = build_handshake_error_from_result(result)
        if handshake_error then
            return fail_handshake(active, client, handshake_error, forget)
        end
        active.ready = true
        for _, tab_session in ipairs(core_mod.list_tabs(active)) do
            if tab_session.loading then
                require("jpr.views.loading").update(tab_session, { stage = 3 })
            end
        end
        client:request("snapshot", nil, function(_, view)
            local live = (core and core_mod.find_preferred_tab(core)) or active
            if is_target_closing(live) or live.client ~= client then
                return
            end
            if view then
                session_mod.show(live, view)
            end
        end)
        if active.mode ~= "local" then
            session_mod.sync(active)
        end
    end)
end

--- Spawns `jpr-review serve` for `session`, registers it in `session_mod.by_tab`,
--- and runs the protocol/version handshake. Callbacks bind to the shared
--- `ReviewCore` when present so closing one tab never orphans sibling tabs.
function M.spawn(session_mod, session, forget)
    local core = core_mod.get_core(session)
    local spawned_client
    local client, spawn_error = rpc.start(build_serve_args_from_session(session), {
        cwd = session.worktree,
        on_notification = function(method, params)
            local active = (core and core_mod.find_preferred_tab(core)) or session
            if not active or is_target_closing(active) or active.client ~= spawned_client then
                return
            end
            session_mod.on_notification(active, method, params)
        end,
        on_exit = function(code, stderr)
            local active = (core and core_mod.find_preferred_tab(core)) or session
            if active then
                session_mod.on_exit(active, code, stderr, spawned_client)
            end
        end,
    })
    if not client then
        if not session.has_restarted then
            forget_all_tabs(session, forget)
            local clean_spawn_error = crash.build_clean_text_from_raw(spawn_error)
            jpr().error(clean_spawn_error ~= "" and clean_spawn_error or "could not start the review engine")
        end
        return false
    end
    spawned_client = client
    session.client = client
    if session.tab ~= nil then
        session_mod.by_tab[session.tab] = session
    end
    handshake(session_mod, session, client, forget)
    return true
end

--- Shuts down `core`'s shared engine process, cancels its stream progress
--- toast, and detaches its shared `BufWritePost` augroup once the last tab
--- closes.
function M.shutdown_core(core)
    if not core or core.closing then
        return
    end
    core.closing = true
    progress.cancel_stream_progress(core)
    local diff_view = package.loaded["jpr.views.diff"]
    if diff_view and diff_view.detach_core_write_hook then
        diff_view.detach_core_write_hook(core)
    end
    if core.client then
        core.client:request("shutdown", nil, function() end)
        core.client:stop()
    end
end

--- Stops every unique active engine client across `by_tab` during `VimLeavePre`.
function M.stop_unique_clients(by_tab)
    local stopped = {}
    for _, active in pairs(by_tab) do
        active.closing = true
        local core = core_mod.get_core(active)
        if core then
            core.closing = true
        end
        local client = active.client
        if client and not stopped[client] then
            stopped[client] = true
            client:stop()
        end
    end
end

return M
