-- Enforces the four-tier Neovim shortcut convention from AGENTS.md against
-- `ava-review.defaults.keys` and `plugin/ava-review.lua`: Tier 1 editor defaults stay
-- `g`-prefixed (or Vim bracket jumps `]x`/`[x`), Tier 2 `<leader>` defaults
-- stay restricted to explicitly approved panel/modal openers, no default keys
-- collide, and every default key has a matching `<Plug>(ava-review-*)` mapping.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/ava-review.lua")
local ava_review = require("ava-review")

-- Only top-level panel and modal openers explicitly approved by the user may
-- use `<leader>` defaults (`palette` and `toggle_agent`).
local APPROVED_LEADER_KEYS = {
    palette = true,
    toggle_agent = true,
}

-- Explicitly approved global tab-aware overrides of built-in Vim `<C-w>`
-- window commands that fall straight through to native Vim outside review tabs.
local APPROVED_WINDOW_OVERRIDES = {
    reset_layout = "<C-w>=",
}

-- Explicitly approved read-only diff sidebar panel shortcuts (`modifiable = false`,
-- never bound in editable review buffers) configurable via `setup({ keys = ... })`.
local APPROVED_PANEL_SHORTCUTS = {
    panel_open_tab = "<C-t>",
    panel_open_vsplit = "<C-v>",
    panel_open_split = "<C-x>",
}

local function create_sorted_key_names_from_table(key_table)
    local key_names = vim.tbl_keys(key_table or {})
    table.sort(key_names)
    return key_names
end

local function is_leader_prefix(key_sequence)
    local lower_sequence = key_sequence:lower()
    return lower_sequence:match("^<leader>") ~= nil or lower_sequence:match("^<localleader>") ~= nil
end

local function is_valid_editor_shortcut(key_sequence)
    if key_sequence == "gg" then
        return false
    end
    if key_sequence:match("^g[%a]$") ~= nil then
        return true
    end
    return key_sequence:match("^[%[%]][%a]$") ~= nil
end

local function key_name_to_plug_mapping(key_name)
    return "<Plug>(ava-review-" .. key_name:gsub("_", "-") .. ")"
end

local function is_approved_exact_override(key_name, key_sequence, approved_window_overrides, approved_panel_shortcuts)
    local approved_window = approved_window_overrides and approved_window_overrides[key_name] or nil
    if approved_window ~= nil and key_sequence == approved_window then
        return true
    end
    local approved_panel = approved_panel_shortcuts and approved_panel_shortcuts[key_name] or nil
    return approved_panel ~= nil and key_sequence == approved_panel
end

local function validate_single_default_key(
    key_name,
    key_sequence,
    approved_leader_keys,
    approved_window_overrides,
    approved_panel_shortcuts
)
    if type(key_sequence) ~= "string" or key_sequence == "" then
        return ("default key %q must be a non-empty string"):format(key_name)
    end
    if is_approved_exact_override(key_name, key_sequence, approved_window_overrides, approved_panel_shortcuts) then
        return nil
    end
    if is_leader_prefix(key_sequence) then
        if not approved_leader_keys[key_name] then
            return ("default key %q (%s) uses <leader> without explicit approval in APPROVED_LEADER_KEYS"):format(
                key_name,
                key_sequence
            )
        end
        if key_sequence:lower():match("^<leader>.+$") == nil then
            return ("approved leader key %q (%s) must use <leader><key>"):format(key_name, key_sequence)
        end
        return nil
    end
    if not is_valid_editor_shortcut(key_sequence) then
        return ("default key %q (%s) must be g-prefixed (excluding gg) or a Vim bracket jump (]x/[x)"):format(
            key_name,
            key_sequence
        )
    end
    return nil
end

local function collect_default_key_violations(
    defaults_keys,
    approved_leader_keys,
    approved_window_overrides,
    approved_panel_shortcuts
)
    local violations = {}
    local seen_sequence_owner = {}
    for _, key_name in ipairs(create_sorted_key_names_from_table(defaults_keys)) do
        local key_sequence = defaults_keys[key_name]
        local entry_violation = validate_single_default_key(
            key_name,
            key_sequence,
            approved_leader_keys,
            approved_window_overrides,
            approved_panel_shortcuts
        )
        if entry_violation then
            violations[#violations + 1] = entry_violation
        elseif seen_sequence_owner[key_sequence] then
            violations[#violations + 1] = ("duplicate default key %q shared by %q and %q"):format(
                key_sequence,
                seen_sequence_owner[key_sequence],
                key_name
            )
        else
            seen_sequence_owner[key_sequence] = key_name
        end
    end
    return violations
end

local function collect_plug_parity_violations(defaults_keys, lookup_normal_map, lookup_visual_map)
    local map_lookup = lookup_normal_map or function(key_sequence)
        return vim.fn.maparg(key_sequence, "n", false, true)
    end
    local visual_lookup = lookup_visual_map or function(key_sequence)
        return vim.fn.maparg(key_sequence, "x", false, true)
    end
    local violations = {}
    for _, key_name in ipairs(create_sorted_key_names_from_table(defaults_keys)) do
        local plug_sequence = key_name_to_plug_mapping(key_name)
        local plug_mapping = map_lookup(plug_sequence)
        if type(plug_mapping) ~= "table" or plug_mapping.lhs ~= plug_sequence then
            violations[#violations + 1] = ("missing Normal-mode %s mapping for default key %q"):format(
                plug_sequence,
                key_name
            )
        end
    end
    local palette_sequence = defaults_keys and defaults_keys.palette or nil
    if type(palette_sequence) == "string" and palette_sequence ~= "" then
        local palette_mapping = map_lookup(palette_sequence)
        if type(palette_mapping) ~= "table" or palette_mapping.rhs ~= "<Plug>(ava-review-palette)" then
            violations[#violations + 1] = ("plugin/ava-review.lua must bind %q to <Plug>(ava-review-palette)"):format(palette_sequence)
        end
    end
    local toggle_agent_sequence = defaults_keys and defaults_keys.toggle_agent or nil
    if type(toggle_agent_sequence) == "string" and toggle_agent_sequence ~= "" then
        local visual_plug = visual_lookup("<Plug>(ava-review-toggle-agent)")
        if type(visual_plug) ~= "table" or visual_plug.lhs ~= "<Plug>(ava-review-toggle-agent)" then
            violations[#violations + 1] = "missing Visual-mode <Plug>(ava-review-toggle-agent) mapping"
        end
        local normal_agent = map_lookup(toggle_agent_sequence)
        if type(normal_agent) ~= "table" or normal_agent.rhs ~= "<Plug>(ava-review-toggle-agent)" then
            violations[#violations + 1] = ("plugin/ava-review.lua must bind Normal %q to <Plug>(ava-review-toggle-agent)"):format(toggle_agent_sequence)
        end
        local visual_agent = visual_lookup(toggle_agent_sequence)
        if type(visual_agent) ~= "table" or visual_agent.rhs ~= "<Plug>(ava-review-toggle-agent)" then
            violations[#violations + 1] = ("plugin/ava-review.lua must bind Visual %q to <Plug>(ava-review-toggle-agent)"):format(toggle_agent_sequence)
        end
    end
    return violations
end

local function has_violation_matching(violations, needle)
    for _, violation in ipairs(violations) do
        if violation:find(needle, 1, true) ~= nil then
            return true
        end
    end
    return false
end

local function test_real_default_keys_satisfy_shortcut_conventions()
    local key_violations = collect_default_key_violations(
        ava_review.defaults.keys,
        APPROVED_LEADER_KEYS,
        APPROVED_WINDOW_OVERRIDES,
        APPROVED_PANEL_SHORTCUTS
    )
    assert(
        #key_violations == 0,
        "ava_review.defaults.keys broke AGENTS.md shortcut conventions:\n" .. table.concat(key_violations, "\n")
    )
end

local function test_plugin_satisfies_plug_parity_for_real_default_keys()
    local plug_violations = collect_plug_parity_violations(ava_review.defaults.keys)
    assert(
        #plug_violations == 0,
        "plugin/ava-review.lua broke default key <Plug> parity:\n" .. table.concat(plug_violations, "\n")
    )
end

local function test_default_key_validator_rejects_disallowed_sequences()
    local invalid_defaults = {
        palette = "<leader>a",
        toggle_agent = "<leader>A",
        unapproved_leader = "<leader>m",
        unapproved_localleader = "<localleader>x",
        bare_editor_key = "v",
        ctrl_editor_key = "<C-m>",
        unapproved_window_key = "<C-w>o",
        meta_editor_key = "<M-s>",
        top_motion_collision = "gg",
        empty_key = "",
        comment = "gc",
        duplicate_comment = "gc",
    }
    local violations = collect_default_key_violations(
        invalid_defaults,
        APPROVED_LEADER_KEYS,
        APPROVED_WINDOW_OVERRIDES,
        APPROVED_PANEL_SHORTCUTS
    )
    assert(has_violation_matching(violations, '"unapproved_leader"'), "rejects unapproved <leader> default")
    assert(has_violation_matching(violations, '"unapproved_localleader"'), "rejects <localleader> default")
    assert(has_violation_matching(violations, '"bare_editor_key"'), "rejects bare single-char editor default")
    assert(has_violation_matching(violations, '"ctrl_editor_key"'), "rejects <C-*> editor default")
    assert(has_violation_matching(violations, '"unapproved_window_key"'), "rejects unapproved <C-w>* override")
    assert(has_violation_matching(violations, '"meta_editor_key"'), "rejects <M-*> editor default")
    assert(has_violation_matching(violations, '"top_motion_collision"'), "rejects gg collision")
    assert(has_violation_matching(violations, '"empty_key"'), "rejects empty default key")
    assert(has_violation_matching(violations, 'duplicate default key "gc"'), "rejects duplicate defaults")
    assert(not has_violation_matching(violations, '"palette"'), "allows approved <leader> palette opener")
    assert(not has_violation_matching(violations, '"toggle_agent"'), "allows approved <leader> agent opener")
end

local function test_default_key_validator_rejects_malformed_approved_overrides()
    local malformed_override_violations = collect_default_key_violations({
        palette = "<leader>",
        toggle_agent = "<localleader>A",
        reset_layout = "<C-w>o",
        panel_open_tab = "<C-n>",
    }, APPROVED_LEADER_KEYS, APPROVED_WINDOW_OVERRIDES, APPROVED_PANEL_SHORTCUTS)
    assert(has_violation_matching(malformed_override_violations, '"palette"'), "rejects bare <leader> without suffix key")
    assert(
        has_violation_matching(malformed_override_violations, '"toggle_agent"'),
        "rejects <localleader> on approved leader key"
    )
    assert(
        has_violation_matching(malformed_override_violations, '"reset_layout"'),
        "rejects unapproved window sequence on approved window override key"
    )
    assert(
        has_violation_matching(malformed_override_violations, '"panel_open_tab"'),
        "rejects unapproved sequence on approved panel shortcut key"
    )
end

local function test_default_key_validator_accepts_conforming_defaults()
    local valid_defaults = {
        palette = "<leader>a",
        toggle_agent = "<leader>A",
        reset_layout = "<C-w>=",
        panel_open_tab = "<C-t>",
        panel_open_vsplit = "<C-v>",
        panel_open_split = "<C-x>",
        comment = "gc",
        comment_mode = "gm",
        next_thread = "]t",
        prev_thread = "[t",
    }
    local violations = collect_default_key_violations(
        valid_defaults,
        APPROVED_LEADER_KEYS,
        APPROVED_WINDOW_OVERRIDES,
        APPROVED_PANEL_SHORTCUTS
    )
    assert(#violations == 0, "valid four-tier defaults pass: " .. table.concat(violations, "\n"))
end

local function test_plug_parity_validator_rejects_missing_plug_mapping()
    local sample_defaults = {
        palette = "<leader>a",
        missing_action = "gm",
    }
    local sample_maps = {
        ["<Plug>(ava-review-palette)"] = { lhs = "<Plug>(ava-review-palette)" },
        ["<leader>a"] = { lhs = "<leader>a", rhs = "<Plug>(ava-review-palette)" },
    }
    local violations = collect_plug_parity_violations(sample_defaults, function(key_sequence)
        return sample_maps[key_sequence] or {}
    end)
    assert(has_violation_matching(violations, "<Plug>(ava-review-missing-action)"), "flags missing <Plug> mapping")
end

local function test_plug_parity_validator_rejects_mismatched_palette_binding()
    local sample_defaults = {
        palette = "<leader>a",
    }
    local sample_maps = {
        ["<Plug>(ava-review-palette)"] = { lhs = "<Plug>(ava-review-palette)" },
        ["<leader>a"] = { lhs = "<leader>a", rhs = "<Plug>(other)" },
    }
    local violations = collect_plug_parity_violations(sample_defaults, function(key_sequence)
        return sample_maps[key_sequence] or {}
    end)
    assert(has_violation_matching(violations, 'bind "<leader>a" to <Plug>(ava-review-palette)'), "flags palette drift")
end

test_real_default_keys_satisfy_shortcut_conventions()
test_plugin_satisfies_plug_parity_for_real_default_keys()
test_default_key_validator_rejects_disallowed_sequences()
test_default_key_validator_rejects_malformed_approved_overrides()
test_default_key_validator_accepts_conforming_defaults()
test_plug_parity_validator_rejects_missing_plug_mapping()
test_plug_parity_validator_rejects_mismatched_palette_binding()

print("shortcut_conventions_spec: ok")
