-- TESTS/start_argv_spec.lua — every program insights starts itself goes through `lib.nvim.cross.executable.argv`,
-- so that Windows cannot take an rg.exe or dot.exe of the current folder (a cloned project) for the installed one.

return function(H)
  local saved_executable = package.loaded["lib.nvim.cross.executable"]
  local system = vim.system
  local started = {}

  package.loaded["lib.nvim.cross.executable"] = {
    argv = function(argv)
      local out = vim.list_extend({}, argv)
      out[1] = "resolved/" .. argv[1]
      return out
    end,
  }
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv, _, on_exit)
    started[#started + 1] = argv[1]
    local result = { code = 0, signal = 0, stdout = "", stderr = "" }
    if on_exit then
      on_exit(result)
    end
    return {
      wait = function()
        return result
      end,
      kill = function() end,
    }
  end

  local ok, err = pcall(function()
    local rg = require("insights.scan.rg")
    rg.exec_sync({ "rg", "--files" })
    rg.exec_async({ "rg", "--files" }, function() end)
    require("insights.imports.graph").render(
      "digraph {}",
      vim.fn.tempname(),
      vim.v.progpath,
      function() end
    )
  end)

  vim.system = system
  package.loaded["lib.nvim.cross.executable"] = saved_executable
  if not ok then
    error(err, 0)
  end
  H.eq(
    table.concat(started, " "),
    "resolved/rg resolved/rg resolved/" .. vim.v.progpath,
    "each start takes the resolved program"
  )
end
