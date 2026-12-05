-- Popup initial-scroll specs: short threads, tall threads with short trailing
-- comments, multi-line tall trailing comments, and line-wrapped trailing comments.
local popup_module = require("ava-review.comments.popup")

local function build_numbered_body(prefix, num_lines)
    local body_lines = {}
    for index = 1, num_lines do
        body_lines[index] = ("%s %d"):format(prefix, index)
    end
    return table.concat(body_lines, "\n")
end

local function get_window_topline(target_window)
    return vim.api.nvim_win_call(target_window, function()
        return vim.fn.winsaveview().topline
    end)
end

local function create_two_message_thread(first_body, second_body)
    return {
        threadId = "T_SCROLL",
        displayLine = 2,
        kind = "published",
        state = "open",
        outdated = false,
        messageCount = 2,
        firstAuthor = "alice",
        snippet = "first",
        messages = {
            {
                id = "M_S1",
                author = "alice",
                body = first_body,
                created = "2026-11-20T00:00:00Z",
                updated = "2026-11-20T00:00:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
            {
                id = "M_S2",
                author = "bob",
                body = second_body,
                created = "2026-11-20T00:01:00Z",
                updated = "2026-11-20T00:01:00Z",
                sync = "published",
                viewerDidAuthor = false,
                reactions = {},
            },
        },
    }
end

local function open_and_find_second_comment_line(context, thread)
    popup_module.open(context.review, { thread })
    local popup_window = context.helpers.find_floating_window()
    assert(popup_window ~= nil and vim.api.nvim_win_is_valid(popup_window), "scroll popup opens")
    local lines = context.get_window_lines(popup_window)
    local second_comment_line = context.helpers.find_line_number(lines, "@bob")
    assert(second_comment_line ~= nil and second_comment_line > 1, "rendered second comment header found")
    return popup_window, second_comment_line
end

return function(context)
    local review = context.review

    local short_window, short_last_first = open_and_find_second_comment_line(
        context,
        create_two_message_thread("short one", "short two")
    )
    assert(vim.api.nvim_win_get_cursor(short_window)[1] == short_last_first, "short thread cursor starts on last comment")
    assert(get_window_topline(short_window) == 1, "short thread keeps topline at 1")
    popup_module.close(review)

    local tall_short_last_window, tall_short_last_first = open_and_find_second_comment_line(
        context,
        create_two_message_thread(build_numbered_body("old", 25), "latest line 1\nlatest line 2")
    )
    local tall_short_topline = get_window_topline(tall_short_last_window)
    assert(vim.api.nvim_win_get_cursor(tall_short_last_window)[1] == tall_short_last_first, "tall thread cursor starts on last")
    assert(tall_short_topline > 1 and tall_short_topline <= tall_short_last_first, "tall thread keeps last comment visible")
    popup_module.close(review)

    local tall_long_last_window, tall_long_last_first = open_and_find_second_comment_line(
        context,
        create_two_message_thread("intro 1\nintro 2\nintro 3", build_numbered_body("long reply", 30))
    )
    assert(vim.api.nvim_win_get_cursor(tall_long_last_window)[1] == tall_long_last_first, "long last comment cursor on last")
    assert(get_window_topline(tall_long_last_window) == tall_long_last_first, "long last comment snaps topline to last start")
    popup_module.close(review)

    local wrapped_window, wrapped_last_first = open_and_find_second_comment_line(
        context,
        create_two_message_thread("intro line", string.rep("wrappedword ", 220))
    )
    assert(vim.api.nvim_win_get_cursor(wrapped_window)[1] == wrapped_last_first, "wrapped last comment cursor on last")
    assert(get_window_topline(wrapped_window) == wrapped_last_first, "wrapped last comment snaps topline to last start")
    popup_module.close(review)
end
