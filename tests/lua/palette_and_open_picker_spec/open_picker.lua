-- `:AvaReview open` PR picker listing, metadata hover, step-back manual input, empty state, and badges specs.
local function test_open_picker_lists_prs_hovers_metadata_and_opens_selected(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local fake_binary = context.write_fake_prs_binary(context.create_two_pr_payload())
    local opened_call = nil
    context.with_stubbed_session_methods({
        open = function(number, repo)
            opened_call = { number = number, repo = repo }
        end,
    }, function()
        ava_review.setup({ binary = fake_binary })
        ava_review.command({ "open" })
        assert(wizard.is_open() == true, ":AvaReview open opens PR picker modal")
        assert(vim.wait(3000, function()
            return wizard.is_open() and helpers.current_text():find("#42  Add OAuth", 1, true) ~= nil
        end), "PR picker loads and paints open PRs")

        local first_text = helpers.current_text()
        assert(first_text:find("▸ #42  Add OAuth", 1, true) ~= nil and first_text:find("#43  WIP refactor  [draft]", 1, true) ~= nil)
        assert(first_text:find("@alice · feat/oauth · updated 2026-11-23", 1, true) ~= nil)
        assert(first_text:find("@bob · refactor/core · updated 2026-11-22", 1, true) == nil)

        helpers.press_key("j")
        local second_text = helpers.current_text()
        assert(second_text:find("▸ #43  WIP refactor  [draft]", 1, true) ~= nil)
        assert(second_text:find("@bob · refactor/core · updated 2026-11-22", 1, true) ~= nil)
        assert(second_text:find("@alice · feat/oauth · updated 2026-11-23", 1, true) == nil)

        helpers.press_key("<CR>")
        assert(wizard.is_open() == false and opened_call ~= nil and opened_call.number == 43)
    end)
end

local function test_review_alias_opens_the_same_pr_picker(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local fake_binary = context.write_fake_prs_binary(context.create_two_pr_payload())
    local opened_call = nil
    context.with_stubbed_session_methods({
        open = function(number, repo)
            opened_call = { number = number, repo = repo }
        end,
    }, function()
        ava_review.setup({ binary = fake_binary })
        ava_review.command({ "review" })
        assert(wizard.is_open() == true, ":AvaReview review opens the same PR picker as :AvaReview open")
        assert(vim.wait(3000, function()
            return wizard.is_open() and helpers.current_text():find("#42  Add OAuth", 1, true) ~= nil
        end), "review alias loads the open pull request list")
        assert(helpers.current_text():find("[review]", 1, true) == nil, "review alias is not drawn as a palette row")
        helpers.press_key("<CR>")
        assert(wizard.is_open() == false and opened_call ~= nil and opened_call.number == 42)
    end)
end

local function test_open_picker_skips_malformed_entries_and_falls_back_on_null_fields(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local payload = '["bad",{"title":"missing number"},{"number":55,"title":null,"author":null,"headRef":null,"isDraft":false,"updatedAt":null}]'
    local fake_binary = context.write_fake_prs_binary(payload)
    context.with_stubbed_session_methods({}, function()
        ava_review.setup({ binary = fake_binary })
        ava_review.command({ "open" })
        assert(vim.wait(3000, function()
            return wizard.is_open() and helpers.current_text():find("#55", 1, true) ~= nil
        end), "PR picker renders valid PR even when malformed entries exist")

        local text = helpers.current_text()
        assert(text:find("vim.NIL", 1, true) == nil, "null title must not render vim.NIL: " .. text)
        assert(text:find("@ghost · updated unknown", 1, true) ~= nil, "null fields fall back safely: " .. text)
    end)
end

local function test_open_picker_steps_back_to_manual_input_and_opens_entered_pr(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local fake_binary = context.write_fake_prs_binary(context.create_two_pr_payload())
    local opened_call = nil
    context.with_stubbed_session_methods({
        open = function(number, repo)
            opened_call = { number = number, repo = repo }
        end,
    }, function()
        ava_review.setup({ binary = fake_binary })
        ava_review.command({ "open" })
        assert(vim.wait(3000, function()
            return wizard.is_open() and helpers.current_text():find("#42  Add OAuth", 1, true) ~= nil
        end), "PR picker loaded before stepping back")

        helpers.press_key("h")
        assert(wizard.is_open() and helpers.current_text():find("Pull Request Source", 1, true) ~= nil)
        helpers.press_key("j<CR>")
        assert(helpers.window_title(helpers.current_floating_window()):find("Pull Request Number or URL", 1, true) ~= nil)
        helpers.press_key("i#99<CR>")
        assert(wizard.is_open() == false and opened_call ~= nil and opened_call.number == 99)
    end)
end

local function test_open_picker_empty_prs_notifies_user(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local fake_binary = context.write_fake_prs_binary("[]")
    context.clear_notifications()
    context.with_stubbed_session_methods({}, function()
        ava_review.setup({ binary = fake_binary })
        ava_review.command({ "open" })
        assert(vim.wait(3000, function()
            return context.has_notification("no open pull requests in this repository", vim.log.levels.INFO)
        end), "empty PR list notifies user: " .. vim.inspect(context.notifications))
        assert(wizard.is_open() == true and helpers.current_text():find("No open pull requests in this repository", 1, true) ~= nil)
    end)
end

local function test_open_picker_suppresses_empty_notification_after_async_cancellation(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local pending_on_result = nil
    context.with_stubbed_session_methods({
        list_open_prs = function(on_result)
            pending_on_result = on_result
        end,
    }, function()
        ava_review.command({ "open" })
        assert(wizard.is_open() == true and pending_on_result ~= nil)
        wizard.close()
        context.clear_notifications()
        pending_on_result({})
        assert(not context.has_notification("no open pull requests in this repository", vim.log.levels.INFO))

        pending_on_result = nil
        ava_review.command({ "open" })
        assert(wizard.is_open() == true and pending_on_result ~= nil)
        helpers.press_key("h")
        assert(helpers.current_text():find("Pull Request Source", 1, true) ~= nil)
        context.clear_notifications()
        pending_on_result({})
        assert(not context.has_notification("no open pull requests in this repository", vim.log.levels.INFO))
        assert(helpers.current_text():find("Pull Request Source", 1, true) ~= nil)
    end)
end

local function test_open_picker_shows_open_badge_for_active_tab_pr(context)
    local helpers, ava_review, wizard = context.helpers, context.ava_review, context.wizard
    local fake_binary = context.write_fake_prs_binary(context.create_two_pr_payload())
    local tab = vim.api.nvim_get_current_tabpage()
    context.with_tab_session({ number = 42, repo = "octo/widgets", tab = tab }, function()
        context.with_stubbed_session_methods({}, function()
            ava_review.setup({ binary = fake_binary })
            ava_review.command({ "open" })
            assert(vim.wait(3000, function()
                return wizard.is_open() and helpers.current_text():find("#42  Add OAuth", 1, true) ~= nil
            end), "PR picker loads with open tab")
            assert(helpers.current_text():find("#42  Add OAuth  [open]", 1, true) ~= nil, "open PR displays [open] badge")
        end)
    end)
end

return function(context)
    test_open_picker_lists_prs_hovers_metadata_and_opens_selected(context)
    test_review_alias_opens_the_same_pr_picker(context)
    test_open_picker_skips_malformed_entries_and_falls_back_on_null_fields(context)
    test_open_picker_steps_back_to_manual_input_and_opens_entered_pr(context)
    test_open_picker_empty_prs_notifies_user(context)
    test_open_picker_suppresses_empty_notification_after_async_cancellation(context)
    test_open_picker_shows_open_badge_for_active_tab_pr(context)
end
