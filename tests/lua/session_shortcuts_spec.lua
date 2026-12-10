-- Specs for review-wide session shortcuts across diff, base split, stream,
-- panel, and conversation buffers, plus custom/disabled key overrides.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local helpers = dofile(root .. "/tests/lua/support/helpers.lua")

local ava_review = require("ava-review")
local session = require("ava-review.session")
local view_mode = require("ava-review.view_mode")
local main_window = require("ava-review.views.main_window")
local conversation_view = require("ava-review.views.conversation")

local function assert_session_maps(buffer, label, expected)
    for lhs, expected_rhs in pairs(expected) do
        local mapping = helpers.find_buffer_map(buffer, "n", lhs)
        if expected_rhs == false then
            assert(mapping == nil, label .. " should not map " .. lhs)
        else
            assert(mapping ~= nil, label .. " missing map " .. lhs)
            assert(mapping.rhs == expected_rhs, label .. " map " .. lhs .. " rhs=" .. tostring(mapping.rhs))
        end
    end
end

local function setup_review_session(setup_options)
    view_mode.path = vim.fn.tempname()
    vim.env.FAKE_ENGINE_LOG = vim.fn.tempname()
    local worktree = vim.fn.tempname()
    vim.fn.mkdir(worktree, "p")
    vim.fn.writefile({ "hello", "new" }, worktree .. "/README.md")

    local options = vim.tbl_deep_extend("force", {
        binary = root .. "/tests/lua/fixtures/fake_engine.sh",
    }, setup_options or {})
    ava_review.setup(options)

    session.start({ worktree = worktree, repo = "octo/widgets", number = 7 })
    local review = session.current()
    assert(vim.wait(3000, function()
        return review.view.pr ~= nil and review.panel ~= nil and review.stream ~= nil and review.stream.layout ~= nil
    end), "review session initialized")
    return review
end

local function test_default_session_shortcuts_bind_on_all_review_buffers()
    local review = setup_review_session({ view = "split" })
    local default_maps = {
        gS = "<Plug>(ava-review-send-agent)",
        gs = "<Plug>(ava-review-submit-review)",
        ["<leader>A"] = "<Plug>(ava-review-toggle-agent)",
        ga = false,
        gp = "<Plug>(ava-review-pr-comment)",
        gm = "<Plug>(ava-review-comment-mode)",
        gP = "<Plug>(ava-review-toggle-panel)",
    }

    assert_session_maps(review.panel.buf, "panel", default_maps)
    assert(helpers.find_buffer_map(review.panel.buf, "x", "<leader>A").rhs == "<Plug>(ava-review-toggle-agent)", "panel binds visual <leader>A")
    assert_session_maps(review.stream.buffers.main, "stream", default_maps)
    assert(helpers.find_buffer_map(review.stream.buffers.main, "x", "<leader>A").rhs == "<Plug>(ava-review-toggle-agent)", "stream binds visual <leader>A")

    local main_window_id = main_window.find(review)
    main_window.edit(review, main_window_id, "README.md", 1)
    assert(vim.wait(3000, function()
        return review.diff.splits[main_window_id] ~= nil
    end), "split diff opened")
    local diff_buffer = vim.api.nvim_win_get_buf(main_window_id)
    local base_buffer = review.diff.splits[main_window_id].base_buf
    assert_session_maps(diff_buffer, "diff", default_maps)
    assert_session_maps(base_buffer, "base", default_maps)

    conversation_view.show(review)
    assert_session_maps(review.conversation.buf, "conversation", default_maps)
    session.close_current()
end

local function test_default_session_shortcuts_dispatch_from_panel()
    local review = setup_review_session({ view = "split" })
    local dispatched = {}
    local original_send = session.send_current
    local original_submit = session.submit_current
    local original_agent = session.agent_current
    local original_pr_comment = session.pr_comment_current
    local original_comment_mode = session.toggle_comment_mode_current
    local original_panel = session.panel_current

    session.send_current = function() dispatched[#dispatched + 1] = "send" end
    session.submit_current = function() dispatched[#dispatched + 1] = "submit" end
    session.agent_current = function() dispatched[#dispatched + 1] = "agent" end
    session.pr_comment_current = function() dispatched[#dispatched + 1] = "pr_comment" end
    session.toggle_comment_mode_current = function() dispatched[#dispatched + 1] = "comment_mode" end
    session.panel_current = function() dispatched[#dispatched + 1] = "panel" end

    vim.api.nvim_set_current_win(review.panel.win)
    helpers.press_key("gS")
    helpers.press_key("gs")
    helpers.press_key("<leader>A")
    helpers.press_key("gp")
    helpers.press_key("gm")
    helpers.press_key("gP")
    assert(
        vim.deep_equal(dispatched, { "send", "submit", "agent", "pr_comment", "comment_mode", "panel" }),
        "session shortcuts dispatch cleanly: " .. vim.inspect(dispatched)
    )

    session.send_current = original_send
    session.submit_current = original_submit
    session.agent_current = original_agent
    session.pr_comment_current = original_pr_comment
    session.toggle_comment_mode_current = original_comment_mode
    session.panel_current = original_panel
    session.close_current()
end

local function test_custom_session_shortcuts_rebind_and_disabled_keys_stay_unbound()
    local review = setup_review_session({
        keys = {
            send_agent = false,
            submit_review = "gR",
            toggle_agent = false,
            comment_mode = "gM",
        },
    })
    local custom_maps = {
        gS = false,
        gs = false,
        ["<leader>A"] = false,
        ga = false,
        gm = false,
        gR = "<Plug>(ava-review-submit-review)",
        gM = "<Plug>(ava-review-comment-mode)",
    }

    assert_session_maps(review.panel.buf, "custom panel", custom_maps)
    assert(helpers.find_buffer_map(review.panel.buf, "x", "<leader>A") == nil, "disabled toggle_agent skips visual <leader>A on panel")
    assert_session_maps(review.stream.buffers.main, "custom stream", custom_maps)
    assert(helpers.find_buffer_map(review.stream.buffers.main, "x", "<leader>A") == nil, "disabled toggle_agent skips visual <leader>A on stream")
    conversation_view.show(review)
    assert_session_maps(review.conversation.buf, "custom conversation", custom_maps)

    -- <Plug> mappings remain available even when default buffer keys are disabled.
    assert(vim.fn.maparg("<Plug>(ava-review-send-agent)", "n") ~= "", "<Plug>(ava-review-send-agent) stays defined")
    assert(vim.fn.maparg("<Plug>(ava-review-submit-review)", "n") ~= "", "<Plug>(ava-review-submit-review) stays defined")
    assert(vim.fn.maparg("<Plug>(ava-review-toggle-agent)", "n") ~= "", "<Plug>(ava-review-toggle-agent) stays defined")
    assert(vim.fn.maparg("<Plug>(ava-review-comment-mode)", "n") ~= "", "<Plug>(ava-review-comment-mode) stays defined")

    session.close_current()
    ava_review.setup({})
end

test_default_session_shortcuts_bind_on_all_review_buffers()
test_default_session_shortcuts_dispatch_from_panel()
test_custom_session_shortcuts_rebind_and_disabled_keys_stay_unbound()

print("session_shortcuts_spec: ok")
