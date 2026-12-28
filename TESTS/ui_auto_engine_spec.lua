-- TESTS/ui_auto_engine_spec.lua -- the "auto" UI of the todo list and of the symbol index follows the engine set in
-- pickers.nvim; without such a choice the orders of this plugin stay.

return function(H)
  local eq = H.eq
  local pick = require("lib.nvim.pick")
  if type(pick.auto) ~= "function" then
    print("n/a  ui_auto_engine_spec: this lib.nvim has no pick.auto")
    return
  end
  local todos = require("insights.todos")
  local symbols = require("insights.symbols.open")
  require("insights.config").setup({})

  local names = { "snacks", "telescope", "fzf-lua" }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name], package.loaded[name] = package.loaded[name], {}
  end

  local engine ---@type string
  local ok, err = pcall(function()
    eq(todos.default_ui(), "snacks", "todos: no choice in pickers.nvim")
    eq(symbols.default_ui(), "telescope", "symbols: no choice in pickers.nvim")

    pick.register("insights-spec", {
      engine = function()
        return engine
      end,
    })
    engine = "fzf-lua"
    eq(todos.default_ui(), "fzf", "todos: the chosen engine goes first")
    eq(symbols.default_ui(), "fzf", "symbols: the chosen engine goes first")
    engine = "telescope"
    eq(todos.default_ui(), "telescope", "todos: telescope goes in front of snacks")
    engine = "snacks"
    eq(symbols.default_ui(), "telescope", "symbols: no snacks list, so nothing changes")
  end)

  pick.unregister("insights-spec")
  for _, name in ipairs(names) do
    package.loaded[name] = saved[name]
  end
  if not ok then
    error(err, 0)
  end
end
