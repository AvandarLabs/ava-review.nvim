-- Enforces the four-tier Neovim shortcut convention from AGENTS.md against
-- `jpr.defaults.keys` and `plugin/jpr.lua`: Tier 1 editor defaults stay
-- `g`-prefixed (or Vim bracket jumps `]x`/`[x`), Tier 2 `<leader>` defaults
-- stay restricted to explicitly approved panel/modal openers, no default keys
-- collide, and every default key has a matching `<Plug>(jpr-*)` mapping.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))))
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

dofile(root .. "/plugin/jpr.lua")
local jpr = require("jpr")

-- Only top-level panel/modal openers explicitly requested by the user may use
-- `<leader>` defaults (`palette` and `toggle_agent`, with JPR-4 migrating them
-- to `<leader>a` and `<leader>A`).
local APPROVED_LEADER_KEYS = {
    palette = true,
    toggle_agent = true,
}

local function create_sorted_key_names_from_table(key_table)
    local key_names = {}
    for key_name in pairs(key_table or {}) do
        key_names[#key_names + 1] = key_name
    end
    table.sort(key_names)
    return key_names
end

local function is_leader_prefix(key_sequence)
    local lower_sequence = key_sequence:lower()
    return lower_sequence:match("^<leader>") ~= nil or lower_sequence:match("^<localleader>") ~= nil
end

local function is_valid_leader_shortcut(key_sequence)
    return key_sequence:lower():match("^<leader>.+$") ~= nil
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
    return "<Plug>(jpr-" .. key_name:gsub("_", "-") .. ")"
end

local function validate_single_default_key(key_name, key_sequence, approved_leader_keys)
    if type(key_sequence) ~= "string" or key_sequence == "" then
        return ("default key %q must be a non-empty string"):format(key_name)
    end
    if is_leader_prefix(key_sequence) then
        if not approved_leader_keys[key_name] then
            return ("default key %q (%s) uses <leader> without explicit approval in APPROVED_LEADER_KEYS"):format(
                key_name,
                key_sequence
            )
        end
        if not is_valid_leader_shortcut(key_sequence) then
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

local function collect_default_key_violations(defaults_keys, approved_leader_keys)
    local violations = {}
    local seen_sequence_owner = {}
    for _, key_name in ipairs(create_sorted_key_names_from_table(defaults_keys)) do
        local key_sequence = defaults_keys[key_name]
        local entry_violation = validate_single_default_key(key_name, key_sequence, approved_leader_keys)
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

local function default_normal_map_lookup(key_sequence)
    return vim.fn.maparg(key_sequence, "n", false, true)
end

local function collect_plug_parity_violations(defaults_keys, lookup_normal_map)
    local lookup = lookup_normal_map or default_normal_map_lookup
    local violations = {}
    for _, key_name in ipairs(create_sorted_key_names_from_table(defaults_keys)) do
        local plug_sequence = key_name_to_plug_mapping(key_name)
        local plug_mapping = lookup(plug_sequence)
        if type(plug_mapping) ~= "table" or plug_mapping.lhs ~= plug_sequence then
            violations[#violations + 1] = ("missing Normal-mode %s mapping for default key %q"):format(
                plug_sequence,
                key_name
            )
        end
    end
    local palette_sequence = defaults_keys and defaults_keys.palette or nil
    if type(palette_sequence) == "string" and palette_sequence ~= "" then
        local palette_mapping = lookup(palette_sequence)
        if type(palette_mapping) ~= "table" or palette_mapping.rhs ~= "<Plug>(jpr-palette)" then
            violations[#violations + 1] = ("plugin/jpr.lua must bind %q to <Plug>(jpr-palette)"):format(palette_sequence)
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
    local key_violations = collect_default_key_violations(jpr.defaults.keys, APPROVED_LEADER_KEYS)
    assert(
        #key_violations == 0,
        "jpr.defaults.keys broke AGENTS.md shortcut conventions:\n" .. table.concat(key_violations, "\n")
    )

    local plug_violations = collect_plug_parity_violations(jpr.defaults.keys)
    assert(
        #plug_violations == 0,
        "plugin/jpr.lua broke default key <Plug> parity:\n" .. table.concat(plug_violations, "\n")
    )
end

local function test_validator_rejects_non_conforming_editor_and_leader_defaults()
    local bad_defaults = {
        palette = "<leader>a",
        toggle_agent = "<leader>A",
        unapproved_leader = "<leader>m",
        unapproved_localleader = "<localleader>x",
        bare_editor_key = "v",
        ctrl_editor_key = "<C-m>",
        meta_editor_key = "<M-s>",
        top_motion_collision = "gg",
        empty_key = "",
        comment = "gc",
        duplicate_comment = "gc",
    }
    local violations = collect_default_key_violations(bad_defaults, APPROVED_LEADER_KEYS)
    assert(has_violation_matching(violations, '"unapproved_leader"'), "rejects unapproved <leader> default")
    assert(has_violation_matching(violations, '"unapproved_localleader"'), "rejects <localleader> default")
    assert(has_violation_matching(violations, '"bare_editor_key"'), "rejects bare single-char editor default")
    assert(has_violation_matching(violations, '"ctrl_editor_key"'), "rejects <C-*> editor default")
    assert(has_violation_matching(violations, '"meta_editor_key"'), "rejects <M-*> editor default")
    assert(has_violation_matching(violations, '"top_motion_collision"'), "rejects gg collision")
    assert(has_violation_matching(violations, '"empty_key"'), "rejects empty default key")
    assert(has_violation_matching(violations, 'duplicate default key "gc"'), "rejects duplicate defaults")
    assert(not has_violation_matching(violations, '"palette"'), "allows approved <leader> palette opener")
    assert(not has_violation_matching(violations, '"toggle_agent"'), "allows approved <leader> agent opener")

    local malformed_leader = collect_default_key_violations({
        palette = "<leader>",
        toggle_agent = "<localleader>A",
    }, APPROVED_LEADER_KEYS)
    assert(has_violation_matching(malformed_leader, '"palette"'), "rejects bare <leader> without suffix key")
    assert(has_violation_matching(malformed_leader, '"toggle_agent"'), "rejects <localleader> on approved leader key")
end

local function test_validator_accepts_g_prefixed_bracket_jumps_and_jpr4_leader_targets()
    local valid_defaults = {
        palette = "<leader>a",
        toggle_agent = "<leader>A",
        comment = "gc",
        comment_mode = "gm",
        next_thread = "]t",
        prev_thread = "[t",
    }
    local violations = collect_default_key_violations(valid_defaults, APPROVED_LEADER_KEYS)
    assert(#violations == 0, "valid four-tier defaults pass: " .. table.concat(violations, "\n"))
end

local function test_plug_parity_validator_catches_missing_plug_and_palette_drift()
    local fake_defaults = {
        palette = "<leader>a",
        comment = "gc",
        missing_action = "gm",
    }
    local fake_maps = {
        ["<Plug>(jpr-palette)"] = { lhs = "<Plug>(jpr-palette)" },
        ["<Plug>(jpr-comment)"] = { lhs = "<Plug>(jpr-comment)" },
        ["<leader>a"] = { lhs = "<leader>a", rhs = "<Plug>(other)" },
    }
    local violations = collect_plug_parity_violations(fake_defaults, function(key_sequence)
        return fake_maps[key_sequence] or {}
    end)
    assert(has_violation_matching(violations, "<Plug>(jpr-missing-action)"), "flags missing <Plug> mapping")
    assert(has_violation_matching(violations, 'bind "<leader>a" to <Plug>(jpr-palette)'), "flags palette drift")
end

test_real_default_keys_satisfy_shortcut_conventions()
test_validator_rejects_non_conforming_editor_and_leader_defaults()
test_validator_accepts_g_prefixed_bracket_jumps_and_jpr4_leader_targets()
test_plug_parity_validator_catches_missing_plug_and_palette_drift()

print("shortcut_conventions_spec: ok")
