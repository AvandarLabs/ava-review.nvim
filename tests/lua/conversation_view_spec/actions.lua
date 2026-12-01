return function(context)
    local root = context.root
    local helpers = context.helpers
    local log = context.log
    local review = context.review
    local conversation_buf = context.conversation_buf
    local errors = context.errors
    local infos = context.infos
    local session = require("jpr.session")
    local main_window = require("jpr.views.main_window")
    local view_mode = require("jpr.view_mode")
    local render_threads = require("jpr.render.threads")
    local conversation = require("jpr.views.conversation")
    local card_gutter = require("jpr.render.threads.card_gutter")

-- 4. Multi-message PR threads: reactions, author checks on e/d, failed X, refresh visibility, q, close.
local pr_threads_fixture = {
    {
        id = "T_CODE",
        origin = "github",
        anchor = { file = "README.md", kind = "line", side = "RIGHT", start = 2, ["end"] = 2 },
        state = "open",
        outdated = false,
        messages = {
            {
                id = "M_CODE",
                author = "bob",
                body = "should not appear in conversation",
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    },
    {
        id = "T_PR_1",
        origin = "github",
        anchor = { kind = "pr", side = "RIGHT" },
        state = "open",
        outdated = false,
        messages = {
            {
                id = "M_PR_OTHER",
                author = "alice",
                body = "Thanks for the fix",
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {
                    { content = "THUMBS_UP", count = 2, viewerHasReacted = true },
                },
            },
            {
                id = "M_PR_REPLY",
                author = "bob",
                body = "Agreed, and one more thought that runs long on purpose so the conversation has to reflow this reply into several shorter lines at any normal window width, and again when the window narrows.",
                created = "2026-11-20T00:30:00Z",
                updated = "2026-11-20T00:30:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    },
    {
        id = "T_PR_2",
        origin = "github",
        anchor = { kind = "pr", side = "RIGHT" },
        state = "open",
        outdated = false,
        messages = {
            {
                id = "M_PR_OWN",
                author = "pablo",
                body = "Offline follow-up",
                created = "2026-11-20T01:00:00Z",
                updated = "2026-11-20T01:00:00Z",
                sync = "failed",
                syncError = "rate limited",
                recoverableBody = "Recovered body",
                viewerDidAuthor = true,
                reactions = {},
            },
        },
    },
    {
        id = "T_PR_LOCAL",
        origin = "local",
        anchor = { kind = "pr", side = "RIGHT" },
        state = "open",
        outdated = false,
        agent = { state = "unsent" },
        messages = {
            {
                id = "M_PR_LOCAL",
                author = "claude",
                body = "Local PR note",
                created = "2026-11-20T02:00:00Z",
                updated = "2026-11-20T02:00:00Z",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    },
}

local original_request = review.client.request
local threads_calls = 0
local pending_threads_callbacks = {}
local hold_threads = false
review.client.request = function(client_self, method, params, callback)
    if method == "threads" then
        threads_calls = threads_calls + 1
        if hold_threads then
            pending_threads_callbacks[#pending_threads_callbacks + 1] = callback
            return
        end
        local copy = vim.deepcopy(pr_threads_fixture)
        vim.schedule(function()
            callback(nil, { threads = copy })
        end)
        return
    end
    return original_request(client_self, method, params, callback)
end

conversation.refresh(review)
assert(vim.wait(3000, function()
    local text = table.concat(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "\n")
    return text:find("Offline follow-up", 1, true) ~= nil
end), "refresh redraws visible conversation")

local rendered_lines = vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false)
local rendered_text = table.concat(rendered_lines, "\n")
local rendered_virt_text = helpers.collect_virt_text(conversation_buf)
assert(rendered_text:find("should not appear in conversation", 1, true) == nil, rendered_text)
assert(rendered_virt_text:find(render_threads.REACTION_EMOJI.THUMBS_UP .. " 2*", 1, true) ~= nil, "reactions rendered: " .. rendered_virt_text)
assert(rendered_text:find("@pablo · 2026-11-20T01:00:00Z · failed", 1, true) ~= nil, "failed tag rendered: " .. rendered_text)
assert(rendered_virt_text:find("error: rate limited", 1, true) ~= nil, "syncError rendered: " .. rendered_virt_text)
assert(rendered_virt_text:find("press e to recover your offline text", 1, true) ~= nil, "recoverable note rendered: " .. rendered_virt_text)
assert(rendered_text:find("@claude · 2026-11-20T02:00:00Z · local · unsent", 1, true) ~= nil, "local tags rendered: " .. rendered_text)
assert(rendered_text:find("[local", 1, true) == nil and rendered_text:find("[failed]", 1, true) == nil, "no bracket badges: " .. rendered_text)
assert(rendered_text:find("[p]romote", 1, true) ~= nil, "local conversation footer includes [p]romote: " .. rendered_text)

local conversation_win = main_window.find(review)
vim.api.nvim_set_current_win(conversation_win)
local other_message_line = helpers.find_line_number(rendered_lines, "Thanks for the fix")
local own_message_line = helpers.find_line_number(rendered_lines, "Offline follow-up")
local local_message_line = helpers.find_line_number(rendered_lines, "Local PR note")
assert(other_message_line ~= nil and own_message_line ~= nil and local_message_line ~= nil, rendered_text)

-- On non-own message: e and d error, X informs, + sends toggleReaction.
vim.api.nvim_win_set_cursor(conversation_win, { other_message_line, 0 })
while #errors > 0 do table.remove(errors) end
helpers.press_key("e")
assert(#errors == 1 and errors[1]:find("own comments", 1, true), vim.inspect(errors))

while #errors > 0 do table.remove(errors) end
local delete_before = #helpers.read_requests(log, "deleteMessage")
helpers.press_key("d")
assert(#errors == 1 and errors[1]:find("own comments", 1, true), vim.inspect(errors))
assert(#helpers.read_requests(log, "deleteMessage") == delete_before, "forbidden d sends no RPC")

while #infos > 0 do table.remove(infos) end
local retry_before = #helpers.read_requests(log, "retryMessage")
helpers.press_key("X")
assert(#infos == 1 and infos[1]:find("not in a failed state", 1, true), vim.inspect(infos))
assert(#helpers.read_requests(log, "retryMessage") == retry_before, "non-failed X sends no RPC")

-- On non-local GitHub thread: r, p, and s inform without opening compose or sending to agent.
while #infos > 0 do table.remove(infos) end
helpers.press_key("r")
assert(#infos == 1 and infos[1]:find("only local threads support replies", 1, true), vim.inspect(infos))
assert(helpers.find_floating_win("Reply") == nil, "r on non-local thread does not open reply compose")

while #infos > 0 do table.remove(infos) end
helpers.press_key("p")
assert(#infos == 1 and infos[1]:find("only local threads can be promoted", 1, true), vim.inspect(infos))
assert(helpers.find_floating_win("Promote") == nil, "p on non-local thread does not open promote compose")

local sent_agent_threads = {}
local original_agent_module = package.loaded["jpr.agent"]
package.loaded["jpr.agent"] = {
    send = function(target_session, thread_id)
        sent_agent_threads[#sent_agent_threads + 1] = { session = target_session, thread_id = thread_id }
    end,
}
while #infos > 0 do table.remove(infos) end
helpers.press_key("s")
assert(#infos == 1 and infos[1]:find("only local threads can be sent", 1, true), vim.inspect(infos))
assert(#sent_agent_threads == 0, "s on non-local thread does not call agent.send")

local original_select = vim.ui.select
vim.ui.select = function(items, _, on_choice)
    assert(vim.deep_equal(items, render_threads.REACTION_ORDER), "reaction picker uses REACTION_ORDER")
    on_choice("ROCKET")
end
local react_before = #helpers.read_requests(log, "toggleReaction")
helpers.press_key("+")
vim.ui.select = original_select
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "toggleReaction") == react_before + 1
end), "+ sends toggleReaction")
local sent_react = helpers.read_requests(log, "toggleReaction")[react_before + 1].params
assert(sent_react.messageId == "M_PR_OTHER" and sent_react.content == "ROCKET", vim.inspect(sent_react))

-- On own failed message: e opens real compose pre-filled with recoverableBody and <C-s> sends editMessage.
vim.api.nvim_win_set_cursor(conversation_win, { own_message_line, 0 })
local edit_before = #helpers.read_requests(log, "editMessage")
helpers.press_key("e")
local edit_win = helpers.find_floating_win("GitHub")
assert(edit_win ~= nil and vim.api.nvim_win_is_valid(edit_win), "e opens real compose window")
local edit_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(edit_win), 0, -1, false)
assert(table.concat(edit_lines, "\n") == "Recovered body", vim.inspect(edit_lines))
helpers.press_key("<C-s>")
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "editMessage") == edit_before + 1
end), "e -> <C-s> sends editMessage")
local sent_edit = helpers.read_requests(log, "editMessage")[edit_before + 1].params
assert(sent_edit.messageId == "M_PR_OWN" and sent_edit.body == "Recovered body", vim.inspect(sent_edit))

-- Restore focus to conversation window for d and X checks.
vim.api.nvim_set_current_win(conversation_win)
vim.api.nvim_win_set_cursor(conversation_win, { own_message_line, 0 })
local original_confirm = vim.fn.confirm
vim.fn.confirm = function()
    return 2
end
helpers.press_key("d")
assert(#helpers.read_requests(log, "deleteMessage") == delete_before, "cancelled confirm sends no deleteMessage")

vim.fn.confirm = function()
    return 1
end
helpers.press_key("d")
vim.fn.confirm = original_confirm
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "deleteMessage") == delete_before + 1
end), "confirmed d sends deleteMessage")
assert(helpers.read_requests(log, "deleteMessage")[delete_before + 1].params.messageId == "M_PR_OWN")

helpers.press_key("X")
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "retryMessage") == retry_before + 1
end), "X on failed message sends retryMessage")
assert(helpers.read_requests(log, "retryMessage")[retry_before + 1].params.messageId == "M_PR_OWN")

-- 4b. Local PR thread actions: r (reply), p (promote), s (send), + guard, d even when not viewerDidAuthor.
vim.api.nvim_set_current_win(conversation_win)
vim.api.nvim_win_set_cursor(conversation_win, { local_message_line, 0 })

local replies_before = #helpers.read_requests(log, "reply")
helpers.press_key("r")
local local_reply_win = helpers.find_floating_win("Local reply")
assert(local_reply_win ~= nil and vim.api.nvim_win_is_valid(local_reply_win), "r opens [Local reply] compose")
vim.api.nvim_buf_set_lines(vim.api.nvim_win_get_buf(local_reply_win), 0, -1, false, { "Follow up locally" })
helpers.press_key("<C-s>")
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "reply") == replies_before + 1
end), "r -> <C-s> sends reply for local PR thread")
assert(helpers.read_requests(log, "reply")[replies_before + 1].params.threadId == "T_PR_LOCAL")

vim.api.nvim_set_current_win(conversation_win)
vim.api.nvim_win_set_cursor(conversation_win, { local_message_line, 0 })
local promotes_before = #helpers.read_requests(log, "promoteThread")
helpers.press_key("p")
local promote_win = helpers.find_floating_win("Promote")
assert(promote_win ~= nil and vim.api.nvim_win_is_valid(promote_win), "p opens [Promote -> GitHub] compose")
assert(helpers.win_title(promote_win):find("[Promote → GitHub] PR Conversation", 1, true) ~= nil, helpers.win_title(promote_win))
assert(table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(promote_win), 0, -1, false), "\n") == "Local PR note")
helpers.press_key("<C-s>")
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "promoteThread") == promotes_before + 1
end), "p -> <C-s> sends promoteThread")
local sent_promote = helpers.read_requests(log, "promoteThread")[promotes_before + 1].params
assert(sent_promote.threadId == "T_PR_LOCAL" and sent_promote.body == "Local PR note", vim.inspect(sent_promote))

vim.api.nvim_set_current_win(conversation_win)
vim.api.nvim_win_set_cursor(conversation_win, { local_message_line, 0 })
helpers.press_key("s")
assert(#sent_agent_threads == 1 and sent_agent_threads[1].session == review and sent_agent_threads[1].thread_id == "T_PR_LOCAL",
    "s delegates single local thread to jpr.agent.send")
package.loaded["jpr.agent"] = original_agent_module

while #infos > 0 do table.remove(infos) end
local react_local_before = #helpers.read_requests(log, "toggleReaction")
helpers.press_key("+")
assert(#infos == 1 and infos[1]:find("reactions apply only to GitHub comments", 1, true), vim.inspect(infos))
assert(#helpers.read_requests(log, "toggleReaction") == react_local_before, "+ on local thread sends no toggleReaction")

local delete_local_before = #helpers.read_requests(log, "deleteMessage")
vim.fn.confirm = function()
    return 1
end
helpers.press_key("d")
vim.fn.confirm = original_confirm
assert(vim.wait(3000, function()
    return #helpers.read_requests(log, "deleteMessage") == delete_local_before + 1
end), "d deletes local thread message even when not viewerDidAuthor")
assert(helpers.read_requests(log, "deleteMessage")[delete_local_before + 1].params.messageId == "M_PR_LOCAL")

-- Verify JprThreadLocal highlight is placed on the [local * unsent] badge line and p guards already-promoted threads.
local badge_line = helpers.find_line_number(rendered_lines, "· local · unsent")
assert(badge_line ~= nil, "local badge line present")
local extmarks = vim.api.nvim_buf_get_extmarks(conversation_buf, -1, { badge_line - 1, 0 }, { badge_line - 1, -1 }, { details = true })
local has_local_highlight = false
for _, mark in ipairs(extmarks) do
    if mark[4] and mark[4].hl_group == "JprThreadLocal" then
        has_local_highlight = true
    end
end
assert(has_local_highlight, "local badge uses JprThreadLocal highlight")

pr_threads_fixture[4].promotedTo = "PRRT_77"
conversation.refresh(review)
assert(vim.wait(3000, function()
    local text = table.concat(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "\n")
    return text:find("· promoted", 1, true) ~= nil
end), "promoted badge rendered")
local promoted_line = helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "Local PR note")
vim.api.nvim_win_set_cursor(conversation_win, { promoted_line, 0 })
while #infos > 0 do table.remove(infos) end
helpers.press_key("p")
assert(#infos == 1 and infos[1]:find("already promoted", 1, true) ~= nil, vim.inspect(infos))
assert(helpers.find_floating_win("Promote") == nil, "p on already-promoted local thread does not open compose")
pr_threads_fixture[4].promotedTo = nil

-- Reply text is reflowed to the window width, a resize reflows it again, and
-- the cursor stays on its message across the relayout.
local function find_reply_range()
    for _, entry in ipairs(review.conversation.layout.message_ranges) do
        if entry.message_id == "M_PR_REPLY" then
            return entry
        end
    end
    return nil
end
local function resize_text_width(text_width)
    vim.api.nvim_win_set_width(conversation_win, text_width + card_gutter.GUTTER_WIDTH)
    vim.api.nvim_exec_autocmds("WinResized", {})
end
local function read_cursor_line()
    return vim.api.nvim_win_get_cursor(conversation_win)[1]
end
local narrow_width = review.conversation.layout.text_width
assert(
    narrow_width == vim.api.nvim_win_get_width(conversation_win) - card_gutter.GUTTER_WIDTH,
    "the layout records the window text width: " .. tostring(narrow_width)
)
local narrow_range = find_reply_range()
for _, line in ipairs(vim.api.nvim_buf_get_lines(conversation_buf, narrow_range.first, narrow_range.last, false)) do
    assert(not line:match("^%s"), "reply body lines carry no leading spaces: [" .. line .. "]")
    assert(vim.fn.strdisplaywidth(line) <= narrow_width - card_gutter.REPLY_INDENT, "reply body lines fit beside the reply indent: " .. line)
end
local own_line = helpers.find_line_number(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "Offline follow-up")
vim.api.nvim_win_set_cursor(conversation_win, { own_line, 0 })
resize_text_width(narrow_width + 10)
local wide_width = vim.api.nvim_win_get_width(conversation_win) - card_gutter.GUTTER_WIDTH
assert(wide_width > narrow_width, "the conversation window widened")
assert(review.conversation.layout.text_width == wide_width, "WinResized reflows at the new width")
local wide_range = find_reply_range()
assert(wide_range.last - wide_range.first < narrow_range.last - narrow_range.first, "a wider window gives the reply fewer lines")
assert(
    vim.api.nvim_buf_get_lines(conversation_buf, read_cursor_line() - 1, read_cursor_line(), false)[1] == "Offline follow-up",
    "the cursor stays on its message across the relayout"
)
assert(
    render_threads.find_message_at_line(review.conversation.layout, read_cursor_line()).message_id == "M_PR_OWN",
    "the message under the cursor is still its message after the resize"
)

-- Outside every message the cursor keeps its place: the blank line after a
-- card follows that card, and the footer stays on the footer.
vim.api.nvim_win_set_cursor(conversation_win, { wide_range.last + 1, 0 })
resize_text_width(narrow_width)
assert(review.conversation.layout.text_width == narrow_width, "narrowing reflows back")
assert(read_cursor_line() == find_reply_range().last + 1, "the cursor stays on the blank line after the reply: " .. read_cursor_line())
resize_text_width(wide_width)
vim.api.nvim_win_set_cursor(conversation_win, { vim.api.nvim_buf_line_count(conversation_buf), 0 })
resize_text_width(narrow_width)
assert(read_cursor_line() == vim.api.nvim_buf_line_count(conversation_buf), "the cursor stays on the footer: " .. read_cursor_line())

-- The blank line under the last card follows that card when a new card is
-- appended below it, rather than keeping its distance from the buffer end.
local function find_message_range(message_id)
    for _, entry in ipairs(review.conversation.layout.message_ranges) do
        if entry.message_id == message_id then
            return entry
        end
    end
    return nil
end
vim.api.nvim_win_set_cursor(conversation_win, { find_message_range("M_PR_LOCAL").last + 1, 0 })
pr_threads_fixture[#pr_threads_fixture + 1] = {
    id = "T_PR_NEW",
    origin = "github",
    anchor = { kind = "pr", side = "RIGHT" },
    state = "open",
    outdated = false,
    messages = {
        { id = "M_PR_NEW", author = "dana", body = "Appended card", created = "2026-11-20T03:00:00Z", updated = "2026-11-20T03:00:00Z", reactions = {} },
    },
}
conversation.refresh(review)
assert(vim.wait(3000, function()
    return find_message_range("M_PR_NEW") ~= nil
end), "the appended card is drawn")
assert(
    read_cursor_line() == find_message_range("M_PR_LOCAL").last + 1,
    "the cursor stays on the blank line under its card: " .. read_cursor_line()
)
table.remove(pr_threads_fixture)
conversation.refresh(review)
assert(vim.wait(3000, function()
    return find_message_range("M_PR_NEW") == nil
end), "the appended card is gone again")

-- Stale threads request_id guard.
hold_threads = true
conversation.refresh(review)
conversation.refresh(review)
assert(#pending_threads_callbacks == 2, "two in-flight threads requests captured")
hold_threads = false
pending_threads_callbacks[1](nil, {
    threads = {
        {
            id = "T_STALE",
            anchor = { kind = "pr", side = "RIGHT" },
            state = "open",
            messages = { { id = "M_STALE", author = "ghost", body = "STALE_TEXT", created = "2026-11-20T00:00:00Z", updated = "2026-11-20T00:00:00Z" } },
        },
    },
})
assert(not table.concat(vim.api.nvim_buf_get_lines(conversation_buf, 0, -1, false), "\n"):find("STALE_TEXT", 1, true),
    "stale request_id response is dropped")
pending_threads_callbacks[2](nil, { threads = pr_threads_fixture })

-- M.refresh does NOT fetch or redraw when conversation buffer is hidden.
view_mode.set("unified")
main_window.edit(review, conversation_win, "README.md", 1)
local calls_while_hidden = threads_calls
conversation.refresh(review)
assert(threads_calls == calls_while_hidden, "refresh does nothing while conversation is hidden")

-- Re-showing the buffer outside show() (`:b`, `<C-^>`, `<C-o>`) after a
-- resize while hidden reflows the cached threads at the window's current
-- width. Threads responses are held so a stray threadsChanged refresh cannot
-- do the reflow instead.
local hidden_text_width = review.conversation.layout.text_width
vim.api.nvim_win_set_width(conversation_win, hidden_text_width + card_gutter.GUTTER_WIDTH + 8)
local reshown_width = vim.api.nvim_win_get_width(conversation_win) - card_gutter.GUTTER_WIDTH
assert(reshown_width ~= hidden_text_width, "the hidden conversation's window was resized")
local first_held_index = #pending_threads_callbacks + 1
hold_threads = true
vim.api.nvim_win_call(conversation_win, function()
    vim.cmd("buffer " .. conversation_buf)
end)
assert(vim.wait(3000, function()
    return review.conversation.layout.text_width == reshown_width
end), "BufWinEnter reflows at the new width: " .. tostring(review.conversation.layout.text_width))
hold_threads = false
for held_index = first_held_index, #pending_threads_callbacks do
    pending_threads_callbacks[held_index](nil, { threads = vim.deepcopy(pr_threads_fixture) })
end

-- Mouse clicks (message select, footer actions, outside passthrough) in dedicated module.
dofile(root .. "/tests/lua/conversation_view_spec/mouse.lua")({
    helpers = helpers,
    main_window = main_window,
    review = review,
    session = session,
})

session.conversation_current()
local quit_buf = vim.api.nvim_win_get_buf(main_window.find(review))
assert(vim.api.nvim_buf_is_valid(quit_buf), "conversation reopened for q")
vim.api.nvim_set_current_win(main_window.find(review))
helpers.press_key("q")
assert(not vim.api.nvim_buf_is_valid(quit_buf), "q wipes conversation buffer")
assert(vim.api.nvim_win_is_valid(review.panel.win), "panel stays open after q")

session.conversation_current()
local close_buf = vim.api.nvim_win_get_buf(main_window.find(review))
conversation.close(review)
assert(not vim.api.nvim_buf_is_valid(close_buf), "close wipes conversation buffer")

review.client.request = original_request

end
