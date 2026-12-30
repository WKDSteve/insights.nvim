-- TESTS/start_argv_spec.lua — every program insights starts itself goes through `lib.nvim.cross.executable.argv`,
-- so that Windows cannot take an rg.exe or dot.exe of the current folder (a cloned project) for the installed one.
-- And a program that is only there does not count as installed: `executable()` says yes for it.

return function(H)
  local saved_executable = package.loaded["lib.nvim.cross.executable"]
  local system = vim.system
  local started = {}
  local installed = true
  local executable = vim.fn.executable
  local cwd = vim.fn.getcwd()
  local dir = vim.fn.tempname()
  local got = {}

  ---@param command string
  ---@return integer code
  local function cli(command)
    -- luacheck: push ignore 122
    local stdout, stderr = io.stdout, io.stderr
    local quiet = { write = function() end }
    io.stdout, io.stderr = quiet, quiet
    local ran, code = pcall(require("insights.cli").run, { command, "--root=" .. dir })
    io.stdout, io.stderr = stdout, stderr
    -- luacheck: pop
    assert(ran, code)
    return code
  end

  package.loaded["lib.nvim.cross.executable"] = {
    argv = function(argv)
      local out = vim.list_extend({}, argv)
      out[1] = "resolved/" .. argv[1]
      return out
    end,
    installed = function()
      return installed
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

    vim.fn.mkdir(dir, "p")
    vim.fn.chdir(dir)
    got.unimported = cli("unimported")

    installed = false
    vim.fn.executable = function()
      return 1
    end
    got.before = #started
    local _, err = rg.run({ "rg" }, "lua")
    got.run = err
    rg.run_async({ "rg" }, "lua", function(_, why)
      got.run_async = why
    end)
    vim.wait(1000, function()
      return got.run_async ~= nil
    end, 5)
    got.graph = require("insights.imports.graph").available()
    got.index =
      select(2, require("insights.symbols.rg_index").build(require("insights.config").get()))[1]
    for _, command in ipairs({ "scan", "todos", "unimported" }) do
      got[command] = cli(command)
    end
    require("insights.imports").scan_cwd()
    got.after = #started
  end)

  vim.fn.chdir(cwd)
  vim.fn.delete(dir, "rf")
  vim.fn.executable = executable
  vim.system = system
  package.loaded["lib.nvim.cross.executable"] = saved_executable
  if not ok then
    error(err, 0)
  end
  H.eq(
    table.concat(started, " "),
    "resolved/rg resolved/rg resolved/" .. vim.v.progpath .. " resolved/rg",
    "each start takes the resolved program"
  )

  local missing = "ripgrep (rg) not found in PATH"
  H.eq(got.run, missing, "run says that ripgrep is missing")
  H.eq(got.run_async, missing, "and so does run_async")
  H.eq(got.index, missing, "and the symbol index")
  H.eq(got.graph, false, "a dot.exe of the current folder is no Graphviz")
  H.eq(got.scan, 3, "insights scan: a program is missing")
  H.eq(got.todos, 3, "insights todos: the same")
  H.eq(got.unimported, 0, "insights unimported walks the folder instead")
  H.eq(got.after, got.before, "nothing was started")
end
