local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local session = require("ava-review.session")
local view_mode = require("ava-review.view_mode")

view_mode.path = vim.fn.tempname()
local log = vim.fn.tempname()
vim.env.FAKE_ENGINE_LOG = log
ava_review.setup({ binary = root .. "/tests/lua/fixtures/fake_engine.sh" })

local worktree = vim.fn.tempname()
vim.fn.mkdir(worktree, "p")
vim.fn.writefile({ "hello", "new", "tail" }, worktree .. "/README.md")

local errors, infos = {}, {}
local original_error, original_info = ava_review.error, ava_review.info
ava_review.error = function(message)
    errors[#errors + 1] = message
end
ava_review.info = function(message)
    infos[#infos + 1] = message
end

-- Calling popup_current without an active session notifies cleanly.
session.popup_current()
assert(#errors == 1 and errors[1]:find("no pull request", 1, true), vim.inspect(errors))
errors, infos = {}, {}

session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
local review = session.current()
assert(vim.wait(3000, function()
    return review.view.pr ~= nil
end), "the review syncs")

local context = {
    root = root,
    helpers = helpers,
    log = log,
    worktree = worktree,
    review = review,
    errors = errors,
    infos = infos,
    get_window_lines = function(window)
        return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(window), 0, -1, false)
    end,
    clear_messages = function()
        for idx = #errors, 1, -1 do errors[idx] = nil end
        for idx = #infos, 1, -1 do infos[idx] = nil end
    end,
}

dofile(root .. "/tests/lua/popup_spec/actions.lua")(context)
dofile(root .. "/tests/lua/popup_spec/multi_thread.lua")(context)
dofile(root .. "/tests/lua/popup_spec/lifecycle.lua")(context)
dofile(root .. "/tests/lua/popup_spec/scroll.lua")(context)

local function create_local_preview(overrides)
    local base = {
        threadId = "loc-1",
        origin = "local",
        kind = "local",
        anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
        displayLine = 2,
        state = "open",
        outdated = false,
        messageCount = 1,
        firstAuthor = "claude",
        snippet = "Check edge case",
        agent = { state = "unsent" },
        messages = {
            {
                id = "loc-m-1",
                author = "claude",
                body = "Check edge case",
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    }
    return vim.tbl_extend("force", base, overrides or {})
end

local function test_non_local_thread_rejects_promote_and_send_keeping_popup_open()
    local main_window = require("ava-review.views.main_window").find(review)
    require("ava-review.views.main_window").edit(review, main_window, "README.md", 1)
    local buffer = vim.api.nvim_win_get_buf(main_window)
    local github_thread = {
        threadId = "T_GH_GUARD",
        origin = "github",
        kind = "published",
        displayLine = 2,
        state = "open",
        outdated = false,
        messageCount = 1,
        firstAuthor = "alice",
        snippet = "github body",
        messages = {
            { id = "M_GH", author = "alice", body = "github body", sync = "published", viewerDidAuthor = false, reactions = {} },
        },
    }
    require("ava-review.views.threads").draw_on_buffer(review, buffer, { github_thread })
    vim.api.nvim_set_current_win(main_window)
    vim.api.nvim_win_set_cursor(main_window, { 2, 0 })
    session.popup_current()
    local popup_window = helpers.find_floating_window()
    assert(popup_window ~= nil and vim.api.nvim_win_is_valid(popup_window), "github popup opens for guard checks")

    local sent_calls = {}
    local original_agent = package.loaded["ava-review.agent"]
    package.loaded["ava-review.agent"] = {
        send = function(target_session, thread_id)
            sent_calls[#sent_calls + 1] = { session = target_session, thread_id = thread_id }
        end,
    }
    context.clear_messages()
    helpers.press_key("p")
    assert(#infos == 1 and infos[1]:find("only local threads can be promoted", 1, true), vim.inspect(infos))
    assert(vim.api.nvim_win_is_valid(popup_window), "popup stays open on non-local promote")

    context.clear_messages()
    helpers.press_key("s")
    assert(#infos == 1 and infos[1]:find("only local threads can be sent", 1, true), vim.inspect(infos))
    assert(#sent_calls == 0, "non-local s does not call agent.send")
    assert(vim.api.nvim_win_is_valid(popup_window), "popup stays open on non-local send")
    package.loaded["ava-review.agent"] = original_agent
    helpers.press_key("q")
end

local function test_local_thread_promotes_refreshes_badge_and_blocks_repromote()
    local popup_module = require("ava-review.comments.popup")
    local local_thread = create_local_preview()
    popup_module.open(review, { local_thread })
    local popup_window = helpers.find_floating_window()
    assert(popup_window ~= nil and vim.api.nvim_win_is_valid(popup_window), "local popup opens")
    local text = table.concat(context.get_window_lines(popup_window), "\n")
    assert(text:find("[local · unsent]", 1, true) ~= nil, text)
    assert(text:find("[p]romote  [s]end", 1, true) ~= nil, text)

    local promotes_before = #helpers.read_requests(log, "promoteThread")
    helpers.press_key("p")
    assert(not vim.api.nvim_win_is_valid(popup_window), "p closes popup window")
    local promote_window = helpers.find_floating_window("Promote")
    assert(promote_window ~= nil and vim.api.nvim_win_is_valid(promote_window), "p opens promote compose")
    local promote_lines = context.get_window_lines(promote_window)
    assert(table.concat(promote_lines, "\n") == "Check edge case", vim.inspect(promote_lines))
    helpers.press_key("<C-s>")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "promoteThread") == promotes_before + 1
    end), "p -> <C-s> sends promoteThread")
    local sent_promote = helpers.read_requests(log, "promoteThread")[promotes_before + 1].params
    assert(sent_promote.threadId == "loc-1" and sent_promote.body == "Check edge case", vim.inspect(sent_promote))

    popup_module.open(review, { create_local_preview() })
    local refresh_window = helpers.find_floating_window()
    popup_module.refresh_from_thread(review, {
        id = "loc-1",
        origin = "local",
        kind = "local",
        state = "open",
        agent = { state = "sent", round = 1 },
        promotedTo = "PRRT_99",
        messages = create_local_preview().messages,
    })
    local refreshed = table.concat(context.get_window_lines(refresh_window), "\n")
    assert(refreshed:find("[local · sent #1] [promoted]", 1, true) ~= nil, refreshed)

    context.clear_messages()
    helpers.press_key("p")
    assert(#infos == 1 and infos[1]:find("already promoted", 1, true) ~= nil, vim.inspect(infos))
    assert(vim.api.nvim_win_is_valid(refresh_window), "already-promoted p keeps popup open")
    assert(helpers.find_floating_window("Promote") == nil, "already-promoted p does not open compose")
    popup_module.close(review)
end

local function test_local_thread_dispatches_agent_send_and_rejects_reactions()
    local popup_module = require("ava-review.comments.popup")
    local sent_calls = {}
    local original_agent = package.loaded["ava-review.agent"]
    package.loaded["ava-review.agent"] = {
        send = function(target_session, thread_id)
            sent_calls[#sent_calls + 1] = { session = target_session, thread_id = thread_id }
        end,
    }
    popup_module.open(review, { create_local_preview() })
    local send_window = helpers.find_floating_window()
    helpers.press_key("s")
    assert(not vim.api.nvim_win_is_valid(send_window), "s closes popup window")
    assert(#sent_calls == 1 and sent_calls[1].session == review and sent_calls[1].thread_id == "loc-1", vim.inspect(sent_calls))
    package.loaded["ava-review.agent"] = original_agent

    popup_module.open(review, { create_local_preview() })
    local react_window = helpers.find_floating_window()
    context.clear_messages()
    local react_before = #helpers.read_requests(log, "toggleReaction")
    helpers.press_key("+")
    assert(#infos == 1 and infos[1]:find("reactions apply only to GitHub comments", 1, true) ~= nil, vim.inspect(infos))
    assert(#helpers.read_requests(log, "toggleReaction") == react_before, "+ on local thread sends no toggleReaction")
    assert(vim.api.nvim_win_is_valid(react_window), "+ on local thread keeps popup open")
    popup_module.close(review)
end

local function test_local_thread_opens_reply_with_history_and_deletes_without_authorship()
    local popup_module = require("ava-review.comments.popup")
    popup_module.open(review, { create_local_preview() })
    local reply_popup = helpers.find_floating_window()
    local replies_before = #helpers.read_requests(log, "reply")
    helpers.press_key("r")
    assert(not vim.api.nvim_win_is_valid(reply_popup), "r on local thread closes popup")
    local reply_window = helpers.find_floating_window("[local] Reply")
    assert(reply_window ~= nil and vim.api.nvim_win_is_valid(reply_window), "r on local thread opens [local] Reply")
    assert(helpers.window_title(reply_window) == " [local] Reply ", helpers.window_title(reply_window))
    local history_window = review.compose and review.compose.history_win
    assert(history_window ~= nil and vim.api.nvim_win_is_valid(history_window), "r on local thread docks history pane")
    vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(reply_window), 0, -1, false, { "Local popup reply" })
    helpers.press_key("<C-s>")
    assert(not vim.api.nvim_win_is_valid(reply_window) and not vim.api.nvim_win_is_valid(history_window), "<C-s> closes both panes")
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "reply") == replies_before + 1
    end), "r on local thread submits reply")
    assert(helpers.read_requests(log, "reply")[replies_before + 1].params.threadId == "loc-1")

    popup_module.open(review, { create_local_preview() })
    local delete_window = helpers.find_floating_window()
    local original_confirm = vim.fn.confirm
    vim.fn.confirm = function()
        return 1
    end
    local deletes_before = #helpers.read_requests(log, "deleteMessage")
    helpers.press_key("d")
    vim.fn.confirm = original_confirm
    assert(vim.wait(3000, function()
        return #helpers.read_requests(log, "deleteMessage") == deletes_before + 1
            and not vim.api.nvim_win_is_valid(delete_window)
    end), "d on local pre-pass finding deletes even when viewerDidAuthor == false")
    assert(helpers.read_requests(log, "deleteMessage")[deletes_before + 1].params.messageId == "loc-m-1")
end

test_non_local_thread_rejects_promote_and_send_keeping_popup_open()
test_local_thread_promotes_refreshes_badge_and_blocks_repromote()
test_local_thread_dispatches_agent_send_and_rejects_reactions()
test_local_thread_opens_reply_with_history_and_deletes_without_authorship()

ava_review.error = original_error
ava_review.info = original_info
session.close_current()

print("popup_spec: ok")
