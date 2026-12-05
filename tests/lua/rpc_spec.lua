local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local rpc = require("ava-review.rpc")

local lines, pending = rpc.split_chunks("", { '{"a":1}', '{"b"' })
assert(vim.deep_equal(lines, { '{"a":1}' }) and pending == '{"b"', "a partial line waits")
lines, pending = rpc.split_chunks(pending, { ":2}", "" })
assert(vim.deep_equal(lines, { '{"b":2}' }) and pending == "", "the rest completes it")

assert(rpc.decode("not json") == nil, "invalid JSON decodes to nil")
assert(rpc.decode('{"id":1,"result":null}').id == 1, "valid JSON decodes")

local notifications, exit_code = {}, nil
local client = assert(rpc.start({ root .. "/tests/lua/fixtures/fake_engine.sh" }, {
    on_notification = function(method, params)
        notifications[#notifications + 1] = { method = method, params = params }
    end,
    on_exit = function(code)
        exit_code = code
    end,
}))

local initialize_answer
client:request("initialize", { protocolVersion = rpc.PROTOCOL_VERSION }, function(rpc_error, result)
    initialize_answer = { rpc_error = rpc_error, result = result }
end)
assert(vim.wait(2000, function()
    return initialize_answer ~= nil
end), "initialize is answered")
assert(
    initialize_answer.rpc_error == nil and initialize_answer.result.protocolVersion == rpc.PROTOCOL_VERSION,
    vim.inspect(initialize_answer)
)

local synced
client:request("sync", nil, function(rpc_error, result)
    synced = { rpc_error = rpc_error, result = result }
end)
assert(vim.wait(2000, function()
    return synced ~= nil
end), "sync is answered")
assert(synced.result.pr.number == 7, vim.inspect(synced))
assert(#notifications == 1 and notifications[1].method == "event", vim.inspect(notifications))
assert(notifications[1].params.type == "synced", "the event is a sync")

local unknown
client:request("frobnicate", nil, function(rpc_error)
    unknown = rpc_error
end)
assert(vim.wait(2000, function()
    return unknown ~= nil
end), "an unknown method is answered")
assert(unknown.code == -32601, vim.inspect(unknown))

local is_stopped
client:request("shutdown", nil, function()
    is_stopped = true
end)
assert(vim.wait(2000, function()
    return is_stopped and exit_code ~= nil
end), "shutdown ends the process")

local late_error
client:request("snapshot", nil, function(rpc_error)
    late_error = rpc_error
end)
assert(late_error and late_error.message:find("not running", 1, true), "requests after exit fail at once")

local missing, missing_error = rpc.start({ root .. "/tests/lua/fixtures/missing-engine" }, {})
assert(
    missing == nil and missing_error:find("could not start", 1, true),
    "a binary that is not executable is an error, not a raise"
)

-- A notification callback that raises does not swallow a response delivered in the same stdout chunk.
vim.v.errmsg = ""
local answered
local isolated = assert(rpc.start({
    "sh",
    "-c",
    'read -r _; printf \'{"jsonrpc":"2.0","method":"event","params":{"type":"syncFailed","message":"offline"}}\\n{"jsonrpc":"2.0","id":1,"result":"after"}\\n\'',
}, {
    on_notification = function()
        error("a broken notification handler")
    end,
}))
isolated:request("ping", nil, function(_, result)
    answered = result
end)
assert(vim.wait(2000, function()
    return answered == "after"
end), "the reply after a failing notification still reaches its callback")
assert(
    vim.v.errmsg:find("a broken notification handler", 1, true) ~= nil,
    "the notification failure still surfaces: " .. tostring(vim.v.errmsg)
)
vim.v.errmsg = ""
isolated:stop()

print("rpc_spec: ok")
