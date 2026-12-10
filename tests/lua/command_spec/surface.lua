local function test_command_aliases_resolve_and_pr_args_parse_numbers_and_urls(ava_review, commands_schema)
    local are_aliases_valid, aliases_error = commands_schema.validate_command_aliases()
    assert(are_aliases_valid == true, "command aliases are valid: " .. tostring(aliases_error))
    assert(
        vim.deep_equal(
            commands_schema.list_command_aliases(),
            {
                { alias = "full", command_id = "stream" },
                { alias = "review", command_id = "open" },
                { alias = "self", command_id = "local" },
            }
        ),
        "full, review, and self are the configured aliases: " .. vim.inspect(commands_schema.list_command_aliases())
    )
    assert(commands_schema.canonicalize_command_id("full") == "stream", "full resolves to stream")
    assert(commands_schema.canonicalize_command_id("review") == "open", "review resolves to open")
    assert(commands_schema.canonicalize_command_id("self") == "local", "self resolves to local")
    assert(commands_schema.canonicalize_command_id("open") == "open", "a canonical id resolves to itself")
    assert(commands_schema.canonicalize_command_id("frobnicate") == nil, "an unknown name does not resolve")
    assert(not vim.tbl_contains(commands_schema.list_command_ids(), "full"), "full is not a command id")
    assert(not vim.tbl_contains(commands_schema.list_command_ids(), "review"), "review is not a command id")
    assert(not vim.tbl_contains(commands_schema.list_command_ids(), "self"), "self is not a command id")

    assert(ava_review.parse_pr_arg("123") == 123, "a bare number")
    assert(ava_review.parse_pr_arg("#45") == 45, "a hash number")
    assert(ava_review.parse_pr_arg("https://github.com/octo/widgets/pull/678") == 678, "a pull request URL")
    assert(ava_review.parse_pr_arg("https://github.com/octo/widgets/pull/678/files") == 678, "a files URL")
    assert(select(2, ava_review.parse_pr_arg("123")) == nil, "a bare number names no repository")
    local url_number, url_repo = ava_review.parse_pr_arg("https://github.com/octo/gadgets/pull/12/files")
    assert(url_number == 12 and url_repo == "octo/gadgets", "a URL names its repository: " .. tostring(url_repo))
    assert(ava_review.parse_pr_arg("abc") == nil, "not a number")
    assert(ava_review.parse_pr_arg("0") == nil, "zero is not a valid PR ID")
    assert(ava_review.parse_pr_arg("#0") == nil, "hash zero is not a valid PR ID")
    assert(ava_review.parse_pr_arg("-5") == nil, "negative number is not a valid PR ID")
    assert(ava_review.parse_pr_arg("3.14") == nil, "float is not a valid PR ID")
    assert(ava_review.parse_pr_arg(nil) == nil, "missing")
end

local function test_plugin_version_matches_cargo_workspace_version(root, ava_review)
    local cargo_toml = table.concat(vim.fn.readfile(root .. "/Cargo.toml"), "\n") .. "\n["
    local workspace_package = cargo_toml:match("%[workspace%.package%](.-)\n%[")
    local cargo_version = workspace_package and workspace_package:match('\nversion%s*=%s*"([^"]+)"')
    assert(cargo_version ~= nil and cargo_version:match("^%d+%.%d+%.%d+$"), "Cargo.toml defines a semver workspace version")
    assert(
        ava_review.VERSION == cargo_version,
        ("ava_review.VERSION (%s) must match Cargo.toml workspace version (%s)"):format(tostring(ava_review.VERSION), tostring(cargo_version))
    )
end

local function test_completions_filter_subcommands_arguments_and_ava_rev_alias(ava_review)
    local all_subcommands = {
        "open", "local", "sync", "toggle", "panel", "reset-layout", "stream",
        "comment", "comment-mode", "suggest", "expand", "summary", "conversation",
        "diff-guide", "guide-markdown", "prep-summary", "test-plan", "walkthrough", "walkthrough-pdf",
        "pr-comment", "submit", "push", "agent", "send", "prepass", "prep", "retarget", "close", "keys",
    }
    assert(vim.deep_equal(ava_review.complete("", "AvaReview "), all_subcommands), "all subcommands for :AvaReview")
    assert(vim.deep_equal(ava_review.complete("", "AvaRev "), all_subcommands), "all subcommands for :AvaRev")
    local completion_cases = {
        { "k", "AvaReview k", { "keys" }, "filtered k subcommand" },
        { "s", "AvaReview s", { "sync", "stream", "suggest", "summary", "submit", "send" }, "filtered s subcommands" },
        { "p", "AvaReview p", { "panel", "prep-summary", "pr-comment", "push", "prepass", "prep" }, "filtered p subcommands" },
        { "c", "AvaReview c", { "comment", "comment-mode", "conversation", "close" }, "filtered c subcommands" },
        { "", "AvaReview open ", {}, "nothing after open subcommand" },
        { "", "AvaReview toggle ", { "unified", "split" }, "toggle argument completions" },
        { "s", "AvaReview toggle s", { "split" }, "filtered toggle argument completion" },
        { "", "AvaReview comment ", { "line", "file", "suggest" }, "comment argument completions" },
        { "", "AvaReview comment-mode ", { "github", "local" }, "comment-mode argument completions" },
        { "l", "AvaReview comment-mode l", { "local" }, "filtered comment-mode argument completion" },
        { "", "AvaReview agent ", { "claude", "codex" }, "agent argument completions" },
        { "", "AvaReview toggle split ", {}, "no completions after subcommand argument" },
        { "", "1,2 AvaReview toggle ", { "unified", "split" }, "spaced range toggle completions" },
        { "s", "1,2 AvaReview toggle s", { "split" }, "spaced range filtered toggle completion" },
        { "c", "'<,'> AvaReview c", { "comment", "comment-mode", "conversation", "close" }, "spaced visual range subcommands" },
        { "f", "AvaReview f", {}, "full alias is not offered by completion" },
        { "re", "AvaReview re", { "reset-layout", "retarget" }, "re completes reset-layout and retarget and excludes review alias" },
        { "r", "AvaReview r", { "reset-layout", "retarget" }, "r completes reset-layout and retarget and excludes review alias" },
        { "k", "AvaRev k", { "keys" }, ":AvaRev alias completes filtered subcommand" },
        { "", "AvaRev toggle ", { "unified", "split" }, ":AvaRev alias completes toggle arguments" },
        { "", "1,2AvaRev toggle ", { "unified", "split" }, "unspaced ranged :AvaRev alias completes toggle arguments" },
        { "s", "1,2 AvaRev toggle s", { "split" }, "ranged :AvaRev alias completes filtered toggle argument" },
        { "c", "'<,'> AvaRev c", { "comment", "comment-mode", "conversation", "close" }, "visual range :AvaRev alias completes subcommands" },
        { "", "AvaRev open https://github.com/octo/AvaReview/pull/12 ", {}, ":AvaRev keeps leading command when argument contains AvaReview" },
    }
    for _, case in ipairs(completion_cases) do
        assert(vim.deep_equal(ava_review.complete(case[1], case[2]), case[3]), case[4])
    end
end

local function test_setup_preserves_default_keys_and_defines_highlight_groups(root, ava_review)
    ava_review.setup({ worktree_cmd = "wt pr {n}" })
    assert(ava_review.config.worktree_cmd == "wt pr {n}", "setup takes options")
    assert(ava_review.config.binary == nil, "setup keeps nil default binary so bundled target/release/ava-review is used")
    assert(ava_review.binary_path() == root .. "/target/release/ava-review", "binary_path resolves bundled release binary")
    assert(ava_review.config.keys.palette == "<leader>a", "setup keeps default palette key")
    assert(ava_review.config.keys.toggle_agent == "<leader>A", "setup keeps default toggle_agent key")
    assert(ava_review.config.keys.reset_layout == "<C-w>=", "setup keeps default reset_layout key")
    assert(ava_review.config.keys.comment == "gc", "setup keeps default keys")
    assert(ava_review.config.keys.comment_mode == "gm", "setup keeps default comment_mode key")
    ava_review.setup({ binary = "/tmp/custom" })
    assert(ava_review.binary_path() == "/tmp/custom", "binary_path honors explicit setup override")
    ava_review.setup({})

    for _, group in ipairs({
        "AvaReviewModified",
        "AvaReviewThreadPublished",
        "AvaReviewThreadDraft",
        "AvaReviewThreadFailed",
        "AvaReviewThreadResolved",
        "AvaReviewReactionActive",
        "AvaReviewAuthor",
    }) do
        assert(vim.fn.hlexists(group) == 1, group .. " highlight group exists")
    end
end

local function test_plugin_registers_commands_completions_plugs_and_palette_overrides(root, ava_review)
    dofile(root .. "/plugin/ava-review.lua")
    local ava_review_command = vim.api.nvim_get_commands({})["AvaReview"]
    assert(ava_review_command ~= nil, ":AvaReview exists")
    assert(ava_review_command.nargs == "*", ":AvaReview accepts zero or more arguments: " .. tostring(ava_review_command.nargs))
    local ava_rev_command = vim.api.nvim_get_commands({})["AvaRev"]
    assert(ava_rev_command ~= nil, ":AvaRev alias command exists")
    assert(ava_rev_command.nargs == "*", ":AvaRev accepts zero or more arguments: " .. tostring(ava_rev_command.nargs))
    assert(
        vim.deep_equal(vim.fn.getcompletion("AvaRev toggle ", "cmdline"), { "unified", "split" }),
        "Neovim cmdline completion wires :AvaRev toggle arguments"
    )
    assert(
        vim.deep_equal(vim.fn.getcompletion("AvaRev k", "cmdline"), { "keys" }),
        "Neovim cmdline completion wires :AvaRev subcommands"
    )

    for _, plug in ipairs({
        "<Plug>(ava-review-palette)", "<Plug>(ava-review-comment)", "<Plug>(ava-review-suggest-comment)",
        "<Plug>(ava-review-file-comment)", "<Plug>(ava-review-pr-comment)", "<Plug>(ava-review-comment-mode)",
        "<Plug>(ava-review-full-diff)", "<Plug>(ava-review-toggle-viewed)", "<Plug>(ava-review-thread-popup)",
        "<Plug>(ava-review-next-thread)", "<Plug>(ava-review-prev-thread)", "<Plug>(ava-review-reset-layout)",
    }) do
        assert(vim.fn.maparg(plug, "n", false, true).lhs == plug, plug .. " exists in normal mode")
    end
    assert(vim.fn.maparg("<Plug>(ava-review-toggle-viewed)", "x", false, true).lhs == nil, "toggle-viewed is Normal-mode only")
    assert(vim.fn.maparg("<Plug>(ava-review-comment-mode)", "x", false, true).lhs == nil, "comment-mode is Normal-mode only")
    assert(vim.fn.maparg("<Plug>(ava-review-reset-layout)", "x", false, true).lhs == nil, "reset-layout is Normal-mode only")
    for _, plug in ipairs({ "<Plug>(ava-review-comment)", "<Plug>(ava-review-suggest-comment)", "<Plug>(ava-review-toggle-agent)" }) do
        assert(vim.fn.maparg(plug, "x", false, true).lhs == plug, plug .. " exists in visual mode")
    end

    assert(vim.fn.maparg("<leader>a", "n", false, true).rhs == "<Plug>(ava-review-palette)", "plugin/ava-review.lua binds default <leader>a to <Plug>(ava-review-palette)")
    assert(vim.fn.maparg("<leader>J", "n", false, true).lhs == nil, "<leader>J is not bound by default")
    ava_review.setup({ keys = { palette = false } })
    assert(vim.fn.maparg("<leader>a", "n", false, true).lhs == nil, "disabling palette key removes default <leader>a")
    assert(vim.fn.maparg("<Plug>(ava-review-palette)", "n", false, true).lhs == "<Plug>(ava-review-palette)", "<Plug>(ava-review-palette) remains defined when palette key is disabled")
    ava_review.setup({ keys = { palette = "<leader>gj" } })
    assert(vim.fn.maparg("<leader>gj", "n", false, true).rhs == "<Plug>(ava-review-palette)", "custom palette key binds to <Plug>(ava-review-palette)")
    assert(vim.fn.maparg("<leader>a", "n", false, true).lhs == nil, "old default palette key stays unbound")
    ava_review.setup({})
    assert(vim.fn.maparg("<leader>a", "n", false, true).rhs == "<Plug>(ava-review-palette)", "default setup restores <leader>a mapping")
    assert(vim.fn.maparg("<leader>gj", "n", false, true).lhs == nil, "previous custom palette key is cleaned up")
end

local function find_global_keymap_in_mode(mode, lhs)
    local target = vim.api.nvim_replace_termcodes(lhs, true, true, true)
    for _, entry in ipairs(vim.api.nvim_get_keymap(mode)) do
        if entry.lhsraw == target then
            return entry
        end
    end
    return nil
end

local function test_toggle_agent_setup_overrides_preserve_global_user_maps(ava_review)
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A").rhs == "<Plug>(ava-review-toggle-agent)", "default <leader>A in " .. mode)
    end
    ava_review.setup({ keys = { toggle_agent = false } })
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A") == nil, "disabling toggle_agent removes global <leader>A in " .. mode)
        assert(vim.fn.maparg("<Plug>(ava-review-toggle-agent)", mode, false, true).lhs == "<Plug>(ava-review-toggle-agent)")
    end

    -- A buffer-local review <leader>A must never trick setup() into deleting
    -- an unrelated global user map.
    local review_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_win_set_buf(0, review_buffer)
    vim.keymap.set({ "n", "x" }, "<leader>A", "<Plug>(ava-review-toggle-agent)", { buffer = review_buffer, remap = true })
    vim.keymap.set({ "n", "x" }, "<leader>A", "<Nop>", { desc = "User custom agent map" })
    ava_review.setup({ keys = { toggle_agent = false } })
    ava_review.setup({ keys = { toggle_agent = "gA" } })
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A").desc == "User custom agent map", "preserves global user <leader>A in " .. mode)
        assert(find_global_keymap_in_mode(mode, "gA").rhs == "<Plug>(ava-review-toggle-agent)", "binds custom gA in " .. mode)
    end
    vim.api.nvim_buf_delete(review_buffer, { force = true })
    pcall(vim.keymap.del, { "n", "x" }, "<leader>A")
    ava_review.setup({})
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A").rhs == "<Plug>(ava-review-toggle-agent)", "restores <leader>A in " .. mode)
        assert(find_global_keymap_in_mode(mode, "gA") == nil, "cleans up previous gA in " .. mode)
    end
end

local function test_toggle_agent_plugin_reload_preserves_user_maps_and_setup_overrides(root, ava_review)
    ava_review.setup({ keys = { toggle_agent = false } })
    vim.g.loaded_ava_review = nil
    dofile(root .. "/plugin/ava-review.lua")
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A") == nil, "reload respects disabled toggle_agent in " .. mode)
    end

    ava_review.setup({ keys = { toggle_agent = "gA" } })
    vim.g.loaded_ava_review = nil
    dofile(root .. "/plugin/ava-review.lua")
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A") == nil, "reload respects remapped toggle_agent in " .. mode)
        assert(find_global_keymap_in_mode(mode, "gA").rhs == "<Plug>(ava-review-toggle-agent)", "gA survives reload in " .. mode)
    end

    ava_review.setup({})
    vim.keymap.set({ "n", "x" }, "<leader>A", "<Nop>", { desc = "Pre-existing user map" })
    vim.g.loaded_ava_review = nil
    dofile(root .. "/plugin/ava-review.lua")
    for _, mode in ipairs({ "n", "x" }) do
        assert(find_global_keymap_in_mode(mode, "<leader>A").desc == "Pre-existing user map", "reload preserves pre-existing <leader>A in " .. mode)
    end
    pcall(vim.keymap.del, { "n", "x" }, "<leader>A")
    ava_review.setup({})
end

local function test_reset_layout_overrides_preserve_user_maps_and_survive_reload(root, ava_review)
    local default_reset_map = vim.fn.maparg("<C-w>=", "n", false, true)
    assert(
        default_reset_map.desc == "Reset Ava Review layout or equalize windows" and default_reset_map.expr == 1 and default_reset_map.noremap == 1,
        "default <C-w>= binds tab-aware non-recursive expr mapping"
    )
    ava_review.setup({ keys = { reset_layout = false } })
    assert(vim.fn.maparg("<C-w>=", "n", false, true).lhs == nil, "disabling reset_layout unbinds default <C-w>=")
    assert(vim.fn.maparg("<Plug>(ava-review-reset-layout)", "n", false, true).lhs == "<Plug>(ava-review-reset-layout)", "<Plug>(ava-review-reset-layout) remains defined when reset_layout key is disabled")
    vim.keymap.set("n", "<C-w>=", "<Nop>", { desc = "User custom equalize" })
    ava_review.setup({ keys = { reset_layout = false } })
    assert(vim.fn.maparg("<C-w>=", "n", false, true).desc == "User custom equalize", "disabling reset_layout never deletes an unrelated user <C-w>= mapping")
    ava_review.setup({ keys = { reset_layout = "g=" } })
    assert(vim.fn.maparg("<C-w>=", "n", false, true).desc == "User custom equalize", "remapping reset_layout preserves unrelated user <C-w>= mapping")
    assert(vim.fn.maparg("g=", "n", false, true).desc == "Reset Ava Review layout or equalize windows", "custom reset_layout key binds tab-aware mapping")
    pcall(vim.keymap.del, "n", "<C-w>=")
    ava_review.setup({})
    assert(vim.fn.maparg("<C-w>=", "n", false, true).desc == "Reset Ava Review layout or equalize windows", "default setup restores <C-w>= mapping")
    assert(vim.fn.maparg("g=", "n", false, true).lhs == nil, "previous custom reset_layout key is cleaned up")

    -- Sourcing plugin/ava-review.lua after setup() must respect disabled or remapped reset_layout.
    ava_review.setup({ keys = { reset_layout = false } })
    vim.g.loaded_ava_review = nil
    dofile(root .. "/plugin/ava-review.lua")
    assert(vim.fn.maparg("<C-w>=", "n", false, true).lhs == nil, "plugin/ava-review.lua does not re-bind <C-w>= when setup() disabled reset_layout")
    ava_review.setup({ keys = { reset_layout = "g=" } })
    vim.g.loaded_ava_review = nil
    dofile(root .. "/plugin/ava-review.lua")
    assert(vim.fn.maparg("<C-w>=", "n", false, true).lhs == nil, "plugin/ava-review.lua does not bind <C-w>= when setup() remapped reset_layout")
    assert(vim.fn.maparg("g=", "n", false, true).desc == "Reset Ava Review layout or equalize windows", "remapped reset_layout stays bound after plugin/ava-review.lua reloads")
    ava_review.setup({})
end

local function test_buffer_keys_bind_defaults_and_skip_disabled_entries(helpers, ava_review)
    ava_review.setup({ keys = { comment = false } })
    local key_buffer = vim.api.nvim_create_buf(false, true)
    ava_review.bind_buffer_keys(key_buffer)
    assert(not helpers.has_buffer_map(key_buffer, "n", "gc") and not helpers.has_buffer_map(key_buffer, "x", "gc"), "disabled comment key is skipped")
    assert(vim.fn.maparg("<Plug>(ava-review-comment)", "n", false, true).lhs == "<Plug>(ava-review-comment)", "<Plug>(ava-review-comment) remains defined")
    assert(helpers.has_buffer_map(key_buffer, "n", "gC") and helpers.has_buffer_map(key_buffer, "x", "gC"), "gC bound in n and x")
    assert(helpers.find_buffer_map(key_buffer, "n", "gC").nowait == 1, "buffer keys use nowait")
    assert(helpers.has_buffer_map(key_buffer, "n", "gf"), "gf bound in n")
    assert(helpers.has_buffer_map(key_buffer, "n", "gF"), "gF bound in n")
    assert(helpers.has_buffer_map(key_buffer, "n", "gv") and not helpers.has_buffer_map(key_buffer, "x", "gv"), "gv bound in n only")
    assert(helpers.has_buffer_map(key_buffer, "n", "gt"), "gt bound in n")
    assert(helpers.has_buffer_map(key_buffer, "n", "]t"), "]t bound in n")
    assert(helpers.has_buffer_map(key_buffer, "n", "[t"), "[t bound in n")
    assert(helpers.has_buffer_map(key_buffer, "n", "gp"), "gp bound to standalone PR comment")
    assert(helpers.has_buffer_map(key_buffer, "n", "gm"), "gm bound to comment mode toggle")
    assert(helpers.has_buffer_map(key_buffer, "n", "gP"), "gP bound to panel toggle")
    assert(helpers.has_buffer_map(key_buffer, "n", "<leader>A") and helpers.has_buffer_map(key_buffer, "x", "<leader>A"), "<leader>A bound to agent toggle in n and x")
    assert(not helpers.has_buffer_map(key_buffer, "n", "ga"), "ga is not bound by default")
    vim.api.nvim_buf_delete(key_buffer, { force = true })
    ava_review.setup({})
end

return function(root)
    local helpers = dofile(root .. "/tests/lua/support/helpers.lua")
    local ava_review = require("ava-review")
    local commands_schema = require("ava-review.commands.schema")

    test_command_aliases_resolve_and_pr_args_parse_numbers_and_urls(ava_review, commands_schema)
    test_plugin_version_matches_cargo_workspace_version(root, ava_review)
    test_completions_filter_subcommands_arguments_and_ava_rev_alias(ava_review)
    test_setup_preserves_default_keys_and_defines_highlight_groups(root, ava_review)
    test_plugin_registers_commands_completions_plugs_and_palette_overrides(root, ava_review)
    test_toggle_agent_setup_overrides_preserve_global_user_maps(ava_review)
    test_toggle_agent_plugin_reload_preserves_user_maps_and_setup_overrides(root, ava_review)
    test_reset_layout_overrides_preserve_user_maps_and_survive_reload(root, ava_review)
    test_buffer_keys_bind_defaults_and_skip_disabled_entries(helpers, ava_review)
end
