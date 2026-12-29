---@module 'insights.symbols.ts_lua_tables'
---@brief Tree-sitter-based Lua table scanner.
---
--- Finds table constructors assigned to variables, dot-index paths, and table fields.
--- Returns entries in the same format as the rest of insights symbols.

local notify = require("insights.util.notify").create("[insights.symbols.ts_lua_tables]")
local lua_scanner = require("insights.symbols.lua_scanner")
local child_of_type = require("insights.util.ts_node").child_of_type
local ts = vim.treesitter

---@internal
---Build full dot-path for nested table assignments like `state.win = {}`.
---@param node TSNode
---@param bufnr integer
---@return string|nil
local function build_table_path(node, bufnr)
  local parts = {}
  local current = node

  while current do
    local t = current:type()
    if t == "dot_index_expression" then
      local field_node = current:field("field")[1]
      if field_node then
        table.insert(parts, 1, ts.get_node_text(field_node, bufnr))
      end
      local tbl_node = current:field("table")[1]
      if tbl_node and tbl_node:type() == "identifier" then
        table.insert(parts, 1, ts.get_node_text(tbl_node, bufnr))
        break
      end
      current = tbl_node
    elseif t == "identifier" then
      table.insert(parts, 1, ts.get_node_text(current, bufnr))
      break
    else
      -- `parent()` is nil at the root, and that is where the climb ends.
      local up = current:parent()
      if not up then
        break
      end
      current = up
    end
  end

  return #parts > 0 and table.concat(parts, ".") or nil
end

---@internal
---The table constructors below `root` that have a name.
---@param root TSNode
---@param source integer|string  the buffer, or the text the tree was made from
---@return Insights.Symbols.Match[]
---@return string|nil err
local function collect(root, source)
  local ok_q, query = pcall(
    ts.query.parse,
    "lua",
    [[
    ; local t = {}  /  t = {}
    (assignment_statement
      (variable_list
        (identifier) @name)
      (expression_list
        (table_constructor)))

    ; state.win = {}
    (assignment_statement
      (variable_list
        (dot_index_expression) @path)
      (expression_list
        (table_constructor)))

    ; { field = {} }
    (field
      name: (identifier) @field_name
      value: (table_constructor))
  ]]
  )
  if not ok_q or not query then
    local reason = (not ok_q) and tostring(query) or "query returned nothing"
    return {}, "Tree-sitter query failed: " .. reason
  end

  local seen = {}
  local result = {}

  for id, node in query:iter_captures(root, source) do
    local capture = query.captures[id]
    local row, col = node:range()
    local name

    if capture == "name" then
      name = ts.get_node_text(node, source)
    elseif capture == "path" then
      name = build_table_path(node, source)
    elseif capture == "field_name" then
      local raw = ts.get_node_text(node, source)
      -- Try to prefix with parent assignment variable for context
      local par = node:parent()
      while par and par:type() ~= "assignment_statement" do
        par = par:parent()
      end
      local ctx = nil
      if par then
        local vl = child_of_type(par, "variable_list")
        if vl then
          ctx = ts.get_node_text(vl, source)
        end
      end
      name = ctx and (ctx .. "." .. raw) or raw
    end

    if name and not seen[name] then
      seen[name] = true
      result[#result + 1] = {
        name = name,
        lnum = row + 1,
        col = col,
        filename = nil,
        func_type = "table",
      }
    end
  end

  return result, nil
end

return lua_scanner.new({ notify = notify, scanning = "for tables", collect = collect })
