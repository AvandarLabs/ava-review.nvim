local function test_command_aliases_and_pr_argument_parsing(jpr, commands_schema)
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

    assert(jpr.parse_pr_arg("123") == 123, "a bare number")
    assert(jpr.parse_pr_arg("#45") == 45, "a hash number")
    assert(jpr.parse_pr_arg("https://github.com/octo/widgets/pull/678") == 678, "a pull request URL")
    assert(jpr.parse_pr_arg("https://github.com/octo/widgets/pull/678/files") == 678, "a files URL")
    assert(select(2, jpr.parse_pr_arg("123")) == nil, "a bare number names no repository")
    local url_number, url_repo = jpr.parse_pr_arg("https://github.com/octo/gadgets/pull/12/files")
    assert(url_number == 12 and url_repo == "octo/gadgets", "a URL names its repository: " .. tostring(url_repo))
    assert(jpr.parse_pr_arg("abc") == nil, "not a number")
    assert(jpr.parse_pr_arg("0") == nil, "zero is not a valid PR ID")
    assert(jpr.parse_pr_arg("#0") == nil, "hash zero is not a valid PR ID")
    assert(jpr.parse_pr_arg("-5") == nil, "negative number is not a valid PR ID")
    assert(jpr.parse_pr_arg("3.14") == nil, "float is not a valid PR ID")
    assert(jpr.parse_pr_arg(nil) == nil, "missing")
end

local function test_cargo_version_parity_and_completions(root, jpr)
    local cargo_toml = table.concat(vim.fn.readfile(root .. "/Cargo.toml"), "\n") .. "\n["
    local workspace_package = cargo_toml:match("%[workspace%.package%](.-)\n%[")
    local cargo_version = workspace_package and workspace_package:match('\nversion%s*=%s*"([^"]+)"')
    assert(cargo_version ~= nil and cargo_version:match("^%d+%.%d+%.%d+$"), "Cargo.toml defines a semver workspace version")
    assert(
        jpr.VERSION == cargo_version,
        ("jpr.VERSION (%s) must match Cargo.toml workspace version (%s)"):format(tostring(jpr.VERSION), tostring(cargo_version))
    )

    assert(
        vim.deep_equal(
            jpr.complete("", "Jpr "),
            { "open", "local", "sync", "toggle", "panel", "reset-layout", "stream", "comment", "comment-mode", "suggest", "expand", "summary", "conversation", "pr-comment", "submit", "push", "agent", "send", "prepass", "close", "keys" }
        ),
        "all subcommands"
    )
    local completion_cases = {
        { "k", "Jpr k", { "keys" }, "filtered k subcommand" },
        { "s", "Jpr s", { "sync", "stream", "suggest", "summary", "submit", "send" }, "filtered s subcommands" },
        { "p", "Jpr p", { "panel", "pr-comment", "push", "prepass" }, "filtered p subcommands" },
        { "c", "Jpr c", { "comment", "comment-mode", "conversation", "close" }, "filtered c subcommands" },
        { "", "Jpr open ", {}, "nothing after open subcommand" },
        { "", "Jpr toggle ", { "unified", "split" }, "toggle argument completions" },
        { "s", "Jpr toggle s", { "split" }, "filtered toggle argument completion" },
        { "", "Jpr comment ", { "line", "file", "suggest" }, "comment argument completions" },
        { "", "Jpr comment-mode ", { "github", "local" }, "comment-mode argument completions" },
        { "l", "Jpr comment-mode l", { "local" }, "filtered comment-mode argument completion" },
        { "", "Jpr agent ", { "claude", "codex" }, "agent argument completions" },
        { "", "Jpr toggle split ", {}, "no completions after subcommand argument" },
        { "", "1,2 Jpr toggle ", { "unified", "split" }, "spaced range toggle completions" },
        { "s", "1,2 Jpr toggle s", { "split" }, "spaced range filtered toggle completion" },
        { "c", "'<,'> Jpr c", { "comment", "comment-mode", "conversation", "close" }, "spaced visual range subcommands" },
        { "f", "Jpr f", {}, "full alias is not offered by completion" },
        { "re", "Jpr re", { "reset-layout" }, "re completes reset-layout and excludes review alias" },
        { "r", "Jpr r", { "reset-layout" }, "r completes reset-layout and excludes review alias" },
    }
    for _, case in ipairs(completion_cases) do
        assert(vim.deep_equal(jpr.complete(case[1], case[2]), case[3]), case[4])
    end
end

local function test_setup_defaults_and_highlight_groups(root, jpr)
    jpr.setup({ worktree_cmd = "wt pr {n}" })
    assert(jpr.config.worktree_cmd == "wt pr {n}", "setup takes options")
    assert(jpr.config.binary == nil, "setup keeps nil default binary so bundled target/release/jpr-review is used")
    assert(jpr.binary_path() == root .. "/target/release/jpr-review", "binary_path resolves bundled release binary")
    assert(jpr.config.keys.palette == "<leader>a", "setup keeps default palette key")
    assert(jpr.config.keys.toggle_agent == "<leader>A", "setup keeps default toggle_agent key")
    assert(jpr.config.keys.reset_layout == "<C-w>=", "setup keeps default reset_layout key")
    assert(jpr.config.keys.comment == "gc", "setup keeps default keys")
    assert(jpr.config.keys.comment_mode == "gm", "setup keeps default comment_mode key")
    jpr.setup({ binary = "/tmp/custom" })
    assert(jpr.binary_path() == "/tmp/custom", "binary_path honors explicit setup override")
    jpr.setup({})

    for _, group in ipairs({
        "JprModified",
        "JprThreadPublished",
        "JprThreadDraft",
        "JprThreadFailed",
        "JprThreadResolved",
        "JprReactionActive",
        "JprAuthor",
    }) do
        assert(vim.fn.hlexists(group) == 1, group .. " highlight group exists")
    end
end

local function test_plug_and_palette_key_overrides(root, jpr)
    dofile(root .. "/plugin/jpr.lua")
    local jpr_command = vim.api.nvim_get_commands({})["Jpr"]
    assert(jpr_command ~= nil, ":Jpr exists")
    assert(jpr_command.nargs == "*", ":Jpr accepts zero or more arguments: " .. tostring(jpr_command.nargs))

    for _, plug in ipairs({
        "<Plug>(jpr-palette)", "<Plug>(jpr-comment)", "<Plug>(jpr-suggest-comment)",
        "<Plug>(jpr-file-comment)", "<Plug>(jpr-pr-comment)", "<Plug>(jpr-comment-mode)",
        "<Plug>(jpr-full-diff)", "<Plug>(jpr-toggle-viewed)", "<Plug>(jpr-thread-popup)",
        "<Plug>(jpr-next-thread)", "<Plug>(jpr-prev-thread)", "<Plug>(jpr-reset-layout)",
    }) do
        assert(vim.fn.maparg(plug, "n", false, true).lhs == plug, plug .. " exists in normal mode")
    end
    assert(vim.fn.maparg("<Plug>(jpr-toggle-viewed)", "x", false, true).lhs == nil, "toggle-viewed is Normal-mode only")
    assert(vim.fn.maparg("<Plug>(jpr-comment-mode)", "x", false, true).lhs == nil, "comment-mode is Normal-mode only")
    assert(vim.fn.maparg("<Plug>(jpr-reset-layout)", "x", false, true).lhs == nil, "reset-layout is Normal-mode only")
    for _, plug in ipairs({ "<Plug>(jpr-comment)", "<Plug>(jpr-suggest-comment)" }) do
        assert(vim.fn.maparg(plug, "x", false, true).lhs == plug, plug .. " exists in visual mode")
    end

    assert(vim.fn.maparg("<leader>a", "n", false, true).rhs == "<Plug>(jpr-palette)", "plugin/jpr.lua binds default <leader>a to <Plug>(jpr-palette)")
    assert(vim.fn.maparg("<leader>J", "n", false, true).lhs == nil, "<leader>J is not bound by default")
    jpr.setup({ keys = { palette = false } })
    assert(vim.fn.maparg("<leader>a", "n", false, true).lhs == nil, "disabling palette key removes default <leader>a")
    assert(vim.fn.maparg("<Plug>(jpr-palette)", "n", false, true).lhs == "<Plug>(jpr-palette)", "<Plug>(jpr-palette) remains defined when palette key is disabled")
    jpr.setup({ keys = { palette = "<leader>gj" } })
    assert(vim.fn.maparg("<leader>gj", "n", false, true).rhs == "<Plug>(jpr-palette)", "custom palette key binds to <Plug>(jpr-palette)")
    assert(vim.fn.maparg("<leader>a", "n", false, true).lhs == nil, "old default palette key stays unbound")
    jpr.setup({})
    assert(vim.fn.maparg("<leader>a", "n", false, true).rhs == "<Plug>(jpr-palette)", "default setup restores <leader>a mapping")
    assert(vim.fn.maparg("<leader>gj", "n", false, true).lhs == nil, "previous custom palette key is cleaned up")
end

local function test_reset_layout_key_overrides_and_reload(root, jpr)
    local default_reset_map = vim.fn.maparg("<C-w>=", "n", false, true)
    assert(
        default_reset_map.desc == "Reset Jpr review layout or equalize windows" and default_reset_map.expr == 1 and default_reset_map.noremap == 1,
        "default <C-w>= binds tab-aware non-recursive expr mapping"
    )
    jpr.setup({ keys = { reset_layout = false } })
    assert(vim.fn.maparg("<C-w>=", "n", false, true).lhs == nil, "disabling reset_layout unbinds default <C-w>=")
    assert(vim.fn.maparg("<Plug>(jpr-reset-layout)", "n", false, true).lhs == "<Plug>(jpr-reset-layout)", "<Plug>(jpr-reset-layout) remains defined when reset_layout key is disabled")
    vim.keymap.set("n", "<C-w>=", "<Nop>", { desc = "User custom equalize" })
    jpr.setup({ keys = { reset_layout = false } })
    assert(vim.fn.maparg("<C-w>=", "n", false, true).desc == "User custom equalize", "disabling reset_layout never deletes an unrelated user <C-w>= mapping")
    jpr.setup({ keys = { reset_layout = "g=" } })
    assert(vim.fn.maparg("<C-w>=", "n", false, true).desc == "User custom equalize", "remapping reset_layout preserves unrelated user <C-w>= mapping")
    assert(vim.fn.maparg("g=", "n", false, true).desc == "Reset Jpr review layout or equalize windows", "custom reset_layout key binds tab-aware mapping")
    pcall(vim.keymap.del, "n", "<C-w>=")
    jpr.setup({})
    assert(vim.fn.maparg("<C-w>=", "n", false, true).desc == "Reset Jpr review layout or equalize windows", "default setup restores <C-w>= mapping")
    assert(vim.fn.maparg("g=", "n", false, true).lhs == nil, "previous custom reset_layout key is cleaned up")

    -- Sourcing plugin/jpr.lua after setup() must respect disabled or remapped reset_layout.
    jpr.setup({ keys = { reset_layout = false } })
    vim.g.loaded_jpr = nil
    dofile(root .. "/plugin/jpr.lua")
    assert(vim.fn.maparg("<C-w>=", "n", false, true).lhs == nil, "plugin/jpr.lua does not re-bind <C-w>= when setup() disabled reset_layout")
    jpr.setup({ keys = { reset_layout = "g=" } })
    vim.g.loaded_jpr = nil
    dofile(root .. "/plugin/jpr.lua")
    assert(vim.fn.maparg("<C-w>=", "n", false, true).lhs == nil, "plugin/jpr.lua does not bind <C-w>= when setup() remapped reset_layout")
    assert(vim.fn.maparg("g=", "n", false, true).desc == "Reset Jpr review layout or equalize windows", "remapped reset_layout stays bound after plugin/jpr.lua reloads")
    jpr.setup({})
end

local function test_buffer_local_key_bindings(helpers, jpr)
    jpr.setup({ keys = { comment = false } })
    local key_buffer = vim.api.nvim_create_buf(false, true)
    jpr.bind_buffer_keys(key_buffer)
    assert(not helpers.has_buffer_map(key_buffer, "n", "gc") and not helpers.has_buffer_map(key_buffer, "x", "gc"), "disabled comment key is skipped")
    assert(vim.fn.maparg("<Plug>(jpr-comment)", "n", false, true).lhs == "<Plug>(jpr-comment)", "<Plug>(jpr-comment) remains defined")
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
    assert(helpers.has_buffer_map(key_buffer, "n", "<leader>A"), "<leader>A bound to agent toggle")
    assert(not helpers.has_buffer_map(key_buffer, "n", "ga"), "ga is not bound by default")
    vim.api.nvim_buf_delete(key_buffer, { force = true })
    jpr.setup({})
end

return function(root)
    local helpers = dofile(root .. "/tests/lua/support/helpers.lua")
    local jpr = require("jpr")
    local commands_schema = require("jpr.commands.schema")

    test_command_aliases_and_pr_argument_parsing(jpr, commands_schema)
    test_cargo_version_parity_and_completions(root, jpr)
    test_setup_defaults_and_highlight_groups(root, jpr)
    test_plug_and_palette_key_overrides(root, jpr)
    test_reset_layout_key_overrides_and_reload(root, jpr)
    test_buffer_local_key_bindings(helpers, jpr)
end
