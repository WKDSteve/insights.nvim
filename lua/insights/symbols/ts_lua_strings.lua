---@module 'insights.symbols.ts_lua_strings'
---@brief Tree-sitter-based Lua string literal scanner.
---
--- Collects all unique string literals from a buffer or cwd.
--- Useful for auditing magic strings, require paths, and event names.

local notify = require("insights.util.notify").create("[insights.symbols.ts_lua_strings]")
local lua_scanner = require("insights.symbols.lua_scanner")
local ts = vim.treesitter

---@internal
---The string literals below `root`, each text once.
---@param root TSNode
---@param source integer|string  the buffer, or the text the tree was made from
---@return Insights.Symbols.Match[]
---@return string|nil err
local function collect(root, source)
  local ok_q, query = pcall(ts.query.parse, "lua", [[ (string) @str ]])
  if not ok_q or not query then
    local reason = (not ok_q) and tostring(query) or "query returned nothing"
    return {}, "Tree-sitter query failed: " .. reason
  end

  local seen = {}
  local result = {}

  for _, node in query:iter_captures(root, source) do
    local text = ts.get_node_text(node, source)
    if text and not seen[text] then
      seen[text] = true
      local row, col = node:range()
      result[#result + 1] = {
        name = text,
        lnum = row + 1,
        col = col,
        filename = nil,
        func_type = "string",
      }
    end
  end

  return result, nil
end

return lua_scanner.new({ notify = notify, scanning = "for strings", collect = collect })
