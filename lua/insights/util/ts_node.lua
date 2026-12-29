---@module 'insights.util.ts_node'
---@brief Small reads of a Tree-sitter node that several modules need.

local M = {}

---First named child of `node` with the given type, or nil.
---
---For what a grammar exposes as a typed *child* and not as a named field: the Lua grammar's
---`assignment_statement -> variable_list, expression_list`, where `node:field("left")` and
---`node:field("variable_list")` are always empty (verified against the bundled grammar).
---@param node TSNode
---@param type_name string
---@return TSNode|nil
function M.child_of_type(node, type_name)
  for i = 0, node:named_child_count() - 1 do
    -- `assert` rather than a guard: an index below the count names a child.
    local ch = assert(node:named_child(i))
    if ch:type() == type_name then
      return ch
    end
  end
  return nil
end

return M
