-- lazy.nvim runs this automatically on plugin install, `:Lazy update`, and `:Lazy build ava-review.nvim`.
local plugin_root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:gsub("^@", ""), ":p:h")
local lua_search_prefix = plugin_root .. "/lua/?.lua;" .. plugin_root .. "/lua/?/init.lua;"
if not vim.startswith(package.path, lua_search_prefix) then
    package.path = lua_search_prefix .. package.path
end

package.loaded["ava-review.build"] = nil
package.loaded["ava-review.binary"] = nil

require("ava-review.build").build_release_binary(plugin_root)
