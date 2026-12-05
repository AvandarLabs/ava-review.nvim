-- RPC request dispatch, progress toast lifecycle, auth-prompt retry, and
-- read-only error reporting for review sessions.
local progress = require("jpr.session.progress")

local M = {}

local function jpr()
    return require("jpr")
end

--- Reports that `session` is in read-only mode after an engine crash.
function M.report_read_only(session_module, session)
    local reopen_hint = session.number and (":Jpr open %d"):format(session.number) or ":Jpr local"
    return jpr().error(
        ("%s is in read-only mode after an engine crash; run :Jpr close and %s"):format(
            session_module.display_label(session),
            reopen_hint
        )
    )
end

local function build_success_message(options, result)
    local message = options and options.success_message
    if type(message) == "function" then
        return message(result)
    end
    return type(message) == "string" and message or nil
end

local function retry_after_auth(request_context, request_error)
    local session = request_context.session
    return require("jpr.auth").prompt_and_resume({
        is_background = false,
        on_authenticated = function()
            if session.closing or not session.client then
                return
            end
            request_context.session_module.request(
                session,
                request_context.method,
                request_context.params,
                request_context.on_result,
                request_context.on_error,
                request_context.options
            )
        end,
        on_cancel = function()
            if request_context.on_error then
                request_context.on_error(request_error)
            end
        end,
    })
end

local function on_request_error(request_context, progress_handle, request_error)
    local on_error = request_context.on_error
    if request_context.session.closing then
        if progress_handle then
            progress_handle:cancel()
        end
        if on_error then
            on_error(request_error)
        end
        return
    end
    if require("jpr.auth").is_rpc_auth_error(request_error) then
        if progress_handle then
            progress_handle:cancel()
        end
        return retry_after_auth(request_context, request_error)
    end
    if on_error then
        on_error(request_error)
    end
    local error_message = ("%s failed: %s"):format(request_context.method, request_error.message)
    if progress_handle then
        return progress_handle:fail(error_message)
    end
    return jpr().error(error_message)
end

--- Sends `method` with `params` to `session`'s engine, handling read-only guards,
--- progress toasts, and interactive auth retries.
function M.send(session_module, session, method, params, on_result, on_error, options)
    if session.is_read_only then
        if on_error then
            on_error()
        end
        return M.report_read_only(session_module, session)
    end
    if not session.client then
        if on_error then
            on_error()
        end
        local reopen_hint = session.number and (":Jpr open %d"):format(session.number) or ":Jpr local"
        return jpr().error(
            ("the review engine for %s is not running; run %s"):format(session_module.display_label(session), reopen_hint)
        )
    end
    local progress_handle = progress.start(session, method, params, options)
    local request_context = {
        session_module = session_module, session = session, method = method,
        params = params, on_result = on_result, on_error = on_error, options = options,
    }
    session.client:request(method, params, function(request_error, result)
        if request_error then
            return on_request_error(request_context, progress_handle, request_error)
        end
        if progress_handle then
            local success_message = build_success_message(options, result)
            if success_message then
                progress_handle:succeed(success_message)
            else
                progress_handle:cancel()
            end
        end
        on_result(result)
    end)
end

return M
