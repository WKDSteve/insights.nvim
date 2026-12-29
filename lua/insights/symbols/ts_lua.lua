---@module 'insights.symbols.ts_lua'
---@brief Tree-sitter-based Lua symbol scanner (more precise than regex).
---
--- Loads each file into a scratch buffer, parses with Neovim's Tree-sitter Lua parser,
--- and extracts function definitions via AST traversal.
--- Slower than rg but produces exact names for complex patterns like
--- `function M.foo:bar()` or `tbl.key = function()`.

local notify = require("insights.util.notify").create("[insights.symbols.ts_lua]")
local lua_scanner = require("insights.symbols.lua_scanner")
local child_of_type = require("insights.util.ts_node").child_of_type
local ts = vim.treesitter

---@internal
---The function definitions below `root`.
---@param root TSNode
---@param source integer|string  the buffer, or the text the tree was made from
---@return Insights.Symbols.Match[]
---@return string|nil err
local function collect(root, source)
  local seen = {}
  local result = {}

  local function visit(node)
    local t = node:type()

    if t == "function_declaration" then
      local name_nodes = node:field("name")
      if name_nodes and #name_nodes > 0 then
        local name = ts.get_node_text(name_nodes[1], source)
        if name and not seen[name] then
          seen[name] = true
          local row, col = name_nodes[1]:range()
          result[#result + 1] = { name = name, lnum = row + 1, col = col }
        end
      end
    end

    if t == "assignment_statement" then
      local var_list = child_of_type(node, "variable_list")
      local expr_list = child_of_type(node, "expression_list")
      -- Each item of a `variable_list`/`expression_list` is exposed under its
      -- own `name`/`value` field, respectively -- both `field()` calls return
      -- EVERY item, not just the first, so a multi-assignment like
      -- `local a, b = 1, function() end` must walk every pair, not just
      -- index 1, or `b`'s definition is silently never even inspected.
      local vn_field = var_list and var_list:field("name")
      local en_field = expr_list and expr_list:field("value")
      if vn_field and en_field then
        for i = 1, math.min(#vn_field, #en_field) do
          local vn = vn_field[i]
          local en = en_field[i]
          if
            en:type() == "function_definition"
            and (vn:type() == "identifier" or vn:type() == "dot_index_expression")
          then
            -- The whole node's text (`M.foo`), not just a `dot_index_expression`'s
            -- `field` child (`foo`) -- the latter drops the dotted prefix, so two
            -- unrelated `M.foo = function() end` / `N.foo = function() end`
            -- definitions in different files would collide under `seen` and one
            -- would silently vanish from the report.
            local name = ts.get_node_text(vn, source)
            if name and not seen[name] then
              seen[name] = true
              local row, col = vn:range()
              result[#result + 1] = { name = name, lnum = row + 1, col = col }
            end
          end
        end
      end
    end

    if t == "field" then
      local fn = node:field("name")
      local fv = node:field("value")
      if fn and fv and #fn > 0 and #fv > 0 then
        if fv[1]:type() == "function_definition" then
          local name = ts.get_node_text(fn[1], source)
          if name and not seen[name] then
            seen[name] = true
            local row, col = fn[1]:range()
            result[#result + 1] = { name = name, lnum = row + 1, col = col }
          end
        end
      end
    end

    for child in node:iter_children() do
      visit(child)
    end
  end

  visit(root)

  return result, nil
end

return lua_scanner.new({ notify = notify, scanning = "with Tree-sitter", collect = collect })
