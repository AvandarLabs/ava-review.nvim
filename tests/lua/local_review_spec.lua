local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")

local function assert_equal(actual, expected, label)
    assert(
        vim.deep_equal(actual, expected),
        ("%s: expected %s, got %s"):format(label, vim.inspect(expected), vim.inspect(actual))
    )
end

local function assert_not_equal(actual, unexpected, label)
    assert(
        not vim.deep_equal(actual, unexpected),
        ("%s: expected value different from %s"):format(label, vim.inspect(unexpected))
    )
end

local helpers = { assert_equal = assert_equal, assert_not_equal = assert_not_equal }
local support_helpers = dofile(root .. "/tests/lua/support/helpers.lua")
local ava_review = require("ava-review")
local binary = require("ava-review.binary")
local panel_render = require("ava-review.render.panel")
local statusline = require("ava-review.render.statusline")
local stream_render = require("ava-review.render.stream")
local session = require("ava-review.session")
local crash = require("ava-review.session.crash")
local compose = require("ava-review.comments.compose")
local commands_schema = require("ava-review.commands.schema")

local notifications = {}
require("ava-review.notify").set_listener(function(_, message, level)
    notifications[#notifications + 1] = { text = "ava-review: " .. message, level = level }
end)

local function clear_notifications()
    for index = #notifications, 1, -1 do
        notifications[index] = nil
    end
end

local function has_notification(substring)
    for _, entry in ipairs(notifications) do
        if entry.text:find(substring, 1, true) ~= nil then
            return true
        end
    end
    return false
end

-- 1. Schema has 21 commands with `local` right after `open`, discriminant-first steps, and ref validation.
local ids = commands_schema.list_command_ids()
helpers.assert_equal(#ids, 23, "expected 23 :AvaReview subcommands")
helpers.assert_equal(ids[1], "open", "first subcommand is open")
helpers.assert_equal(ids[2], "local", "second subcommand is local")
local local_spec = commands_schema.find_command_spec("local")
helpers.assert_equal(local_spec.label, "Review Current Worktree", "local label")
helpers.assert_equal(local_spec.steps[1].id, "comparison_mode", "discriminant-first comparison step")
helpers.assert_equal(local_spec.steps[2].id, "base", "conditional base step")
helpers.assert_equal(local_spec.steps[2].when({ comparison_mode = "auto" }), false, "auto hides base step")
helpers.assert_equal(local_spec.steps[2].when({ comparison_mode = "base" }), true, "custom shows base step")
local is_valid_bad_dash = local_spec.steps[2].validate("-bad")
helpers.assert_equal(is_valid_bad_dash, false, "leading dash rejected")
local is_valid_whitespace = local_spec.steps[2].validate("a b")
helpers.assert_equal(is_valid_whitespace, false, "whitespace rejected")
local is_valid_head = local_spec.steps[2].validate("HEAD")
helpers.assert_equal(is_valid_head, true, "HEAD accepted")

-- 2. Direct `:AvaReview local`, `:AvaReview self` alias, and explicit base ref dispatch (without adding `self` to palette).
helpers.assert_equal(commands_schema.find_command_spec("self"), nil, "self alias is not in command palette schema")
local captured_base_args = {}
local original_open_local = session.open_local
session.open_local = function(base_ref)
    captured_base_args[#captured_base_args + 1] = base_ref or "<nil>"
end
ava_review.command({ "local" })
ava_review.command({ "local", "HEAD" })
ava_review.command({ "self" })
ava_review.command({ "self", "HEAD" })
clear_notifications()
ava_review.command({ "self", "HEAD", "extra" })
session.open_local = original_open_local
helpers.assert_equal(captured_base_args, { "<nil>", "HEAD", "<nil>", "HEAD" }, "direct :AvaReview local and :AvaReview self dispatch")
helpers.assert_equal(has_notification("too many arguments"), true, "extra arg on :AvaReview self errors")

-- 3. `binary.create_agent_env_from_session` omits AVA_REVIEW_PR when nil and sets string when numeric.
local local_env = binary.create_agent_env_from_session("ava-review", "/tmp/local.sock", nil, "/usr/bin")
helpers.assert_equal(local_env.AVA_REVIEW_PR, nil, "AVA_REVIEW_PR omitted in local mode")
helpers.assert_equal(local_env.AVA_REVIEW_SOCKET, "/tmp/local.sock", "AVA_REVIEW_SOCKET preserved")
local pr_env = binary.create_agent_env_from_session("ava-review", "/tmp/pr.sock", 7, "/usr/bin")
helpers.assert_equal(pr_env.AVA_REVIEW_PR, "7", "AVA_REVIEW_PR set for numeric PR")

-- 4. Panel, statusline, and stream key in local mode vs linked PR mode.
local local_view = {
    localContext = { branch = "feat/x", baseRef = "develop", baseSha = "base111" },
    files = {
        { path = "src/a.rs", additions = 3, deletions = 1, viewed = "VIEWED", threads = 1, localThreads = 1, isLocalOnly = true },
        { path = "src/b.rs", additions = 2, deletions = 0, viewed = "UNVIEWED", threads = 0, localThreads = 0, isLocalOnly = true },
    },
    viewedCount = 1,
    threadCount = 1,
    localUnsentCount = 2,
    queuedCount = 0,
    sync = { state = "never" },
    worktreeStatus = { isDirty = true, ahead = 1, behind = 0 },
}
local built_local = panel_render.build(local_view, 1000)
helpers.assert_equal(built_local.lines[1], "LOCAL feat/x vs develop", "local panel header")
helpers.assert_equal(built_local.lines[4], "local only · :AvaReview sync to link PR", "local panel sync hint")
helpers.assert_equal(built_local.lines[5], "comments: [local]", "local panel comment mode pill")
helpers.assert_equal(built_local.lines[6], "filter: [u] all files", "local panel filter pill")
helpers.assert_equal(built_local.lines[8], "  📄 Diff summary", "local diff summary row label")
helpers.assert_equal(built_local.lines[9], "  💬 Local Notes", "local notes row label")
for line_number in pairs(built_local.paths) do
    helpers.assert_equal(built_local.lines[line_number]:find("[local]", 1, true), nil, "suppresses redundant [local] badge on file rows in unlinked local mode")
end

local local_session = {
    mode = "local",
    tab = vim.api.nvim_get_current_tabpage(),
    worktree = "/tmp/wt-local",
    branch = "feat/x",
    base_ref = "develop",
    view = local_view,
}
helpers.assert_equal(
    statusline.build_statusline_from_session(local_session),
    "LOCAL feat/x · [local] · dirty ↑1 · 1/2 viewed · 2 local",
    "local statusline formatting"
)
helpers.assert_equal(session.buf_key(local_session), "local-" .. tostring(local_session.tab), "local buf_key")

local key_v1 = stream_render.build_key_from_view(local_view)
local local_view_moved = vim.deepcopy(local_view)
local_view_moved.localContext.baseSha = "base222"
helpers.assert_not_equal(stream_render.build_key_from_view(local_view_moved), key_v1, "stream key changes when baseSha moves")

local linked_view = {
    pr = { number = 7, owner = "octo", repo = "widgets", title = "Ship it", headSha = "h1", baseSha = "b1" },
    files = {
        { path = "src/a.rs", additions = 3, deletions = 1, viewed = "VIEWED", threads = 0, localThreads = 0, isLocalOnly = false },
        { path = "src/c.rs", additions = 1, deletions = 0, viewed = "UNVIEWED", threads = 0, localThreads = 0, isLocalOnly = true },
    },
    viewedCount = 1,
    threadCount = 0,
    localUnsentCount = 0,
    queuedCount = 0,
    sync = { state = "synced", at = 995 },
}
local built_linked = panel_render.build(linked_view, 1000)
helpers.assert_equal(built_linked.lines[1], "#7 Ship it", "linked PR panel header")
helpers.assert_equal(built_linked.lines[5], "comments: [github] (gm)", "linked PR comment mode pill")
helpers.assert_equal(built_linked.lines[6], "filter: [u] all files", "linked PR filter pill")
helpers.assert_equal(built_linked.lines[8], "  📄 Diff summary", "linked PR diff summary row")
helpers.assert_equal(built_linked.lines[9], "  💬 Conversation", "linked PR conversation row")
helpers.assert_not_equal(stream_render.build_key_from_view(linked_view), key_v1, "stream key changes on PR upgrade")

-- 5. Mid-session upgrade in `session.show` updates session metadata and notifies user.
clear_notifications()
local upgrade_session = {
    mode = "local",
    tab = vim.api.nvim_get_current_tabpage(),
    worktree = "/tmp/wt-local",
    branch = "feat/x",
    base_ref = "develop",
    view = local_view,
    is_read_only = true, -- skip stream/diff RPC calls in pure unit test
}
session.show(upgrade_session, vim.deepcopy(linked_view))
helpers.assert_equal(upgrade_session.mode, "pr", "mode upgraded to pr")
helpers.assert_equal(upgrade_session.number, 7, "number populated on upgrade")
helpers.assert_equal(upgrade_session.repo, "octo/widgets", "repo populated on upgrade")
helpers.assert_equal(has_notification("Linked to PR #7"), true, "upgrade notification emitted")
helpers.assert_equal(
    statusline.build_statusline_from_session(upgrade_session),
    "PR #7 · [read-only] · [github] · 1/2 viewed",
    "statusline switches to PR #7 after upgrade"
)

-- 6. Compose locks destination to local in unlinked local session.
local compose_session = {
    mode = "local",
    tab = vim.api.nvim_get_current_tabpage(),
    branch = "feat/x",
    view = local_view,
}
compose.open_new(compose_session, { kind = "line", file = "src/a.rs", start = 1, ["end"] = 1, side = "RIGHT" })
local compose_window = support_helpers.find_floating_window("[local]")
assert(compose_window ~= nil, "compose float opened in local mode")
helpers.assert_equal(support_helpers.window_title(compose_window), " [local] src/a.rs:1 ", "local compose title")
support_helpers.press_key("<C-g>")
helpers.assert_equal(support_helpers.window_title(compose_window), " [local] src/a.rs:1 ", "<C-g> cannot flip destination in unlinked local session")
local window_config = vim.api.nvim_win_get_config(compose_window)
local footer_text = type(window_config.footer) == "table" and window_config.footer[1][1] or tostring(window_config.footer or "")
helpers.assert_equal(footer_text, " <C-s> save · local review (no linked PR) · q cancel ", "local compose footer")
compose.close(compose_session)

-- 7. Crash log path & session label handle nil PR number cleanly.
local local_log = crash.build_log_path_from_number(nil, "feat/x")
helpers.assert_equal(local_log:find("engine-local-feat-x.log", 1, true) ~= nil, true, "local crash log filename")
helpers.assert_equal(crash.build_session_label(local_session), "local review (feat/x)", "local session label")

-- 8. Tab reuse and mismatch notice in `open_from_local_probe_result`.
clear_notifications()
local tab = vim.api.nvim_get_current_tabpage()
session.by_tab[tab] = local_session
session.open_from_local_probe_result({ mode = "local", worktree = "/tmp/wt-local", branch = "feat/x", baseRef = "HEAD", baseSha = "abc" })
helpers.assert_equal(has_notification("run :AvaReview close to switch"), true, "mismatch notice emitted on baseRef mismatch")
session.by_tab[tab] = nil

print("local_review_spec: ok")
