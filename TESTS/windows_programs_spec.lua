-- TESTS/windows_programs_spec.lua — an rg.exe that a cloned project brings along is neither started nor taken for an
-- installed ripgrep. Nothing is started here: `uv.spawn` is replaced, the planted rg.exe is a text file.

return function(H)
  if vim.fn.has("win32") ~= 1 then
    print("n/a  only Windows looks for a program in the current folder")
    return
  end

  local uv = vim.uv
  local dir, cleanup = H.fixture("windows-programs")
  vim.fn.writefile({ "not a program" }, dir .. "/rg.exe")
  vim.fn.writefile({ "export default () => <Lost/>" }, dir .. "/a.tsx")
  vim.fn.mkdir(dir .. "/path")

  local cwd, shell, path = vim.fn.getcwd(), vim.o.shell, vim.env.PATH
  local guard = vim.env.NoDefaultCurrentDirectoryInExePath
  local spawn = uv.spawn
  local real_stdout, real_stderr = io.stdout, io.stderr
  local started, out, err = {}, {}, {}

  local function sink(store)
    return {
      write = function(_, ...)
        store[#store + 1] = table.concat({ ... })
      end,
    }
  end

  ---@param argv string[]
  ---@return integer code
  local function run(argv)
    started, out, err = {}, {}, {}
    argv[#argv + 1] = "--root=" .. dir
    -- luacheck: push ignore 122
    io.stdout, io.stderr = sink(out), sink(err)
    local ok, code = pcall(require("insights.cli").run, argv)
    io.stdout, io.stderr = real_stdout, real_stderr
    -- luacheck: pop
    vim.fn.chdir(cwd)
    if not ok then
      error(code, 0)
    end
    return code
  end

  local done, e = pcall(function()
    -- Set in some environments (Claude Code), and hides what a plain cmd.exe start does.
    vim.env.NoDefaultCurrentDirectoryInExePath = nil
    vim.o.shell = "cmd.exe"
    ---@diagnostic disable-next-line: duplicate-set-field
    uv.spawn = function(cmd)
      started[#started + 1] = vim.fs.normalize(cmd)
      return nil, "ENOENT: not started by this spec", "ENOENT"
    end

    -- An installed rg on $PATH: that one is started, not the one of the project.
    vim.fn.writefile({ "not a program" }, dir .. "/path/rg.exe")
    vim.env.PATH = (dir .. "/path"):gsub("/", "\\")
    pcall(run, { "unimported" })
    H.eq(#started, 1, "unimported asks rg for the files")
    H.eq(
      started[1]:lower(),
      (dir .. "/path/rg.exe"):lower(),
      "unimported starts the installed ripgrep"
    )

    -- No rg on $PATH: the one of the project does not count as installed.
    vim.env.PATH = "C:\\nowhere"
    H.eq(run({ "unimported" }), 0, "unimported walks the folder without rg")
    H.contains(table.concat(out), "a.tsx:1: <Lost>", "and finds the file")
    for _, command in ipairs({ "todos", "scan" }) do
      H.eq(run({ command }), 3, command .. ": exit 3, ripgrep is missing")
      H.contains(table.concat(err), "ripgrep (rg) not found", command)
    end
    H.eq(run({ "imports" }), 0, "imports lists the files without rg")
    vim.fn.chdir(dir)
    local rg = require("insights.scan.rg")
    local _, why = rg.run({ "rg", "--files" })
    H.contains(tostring(why), "ripgrep (rg) not found", "rg.run")
    local later
    rg.run_async({ "rg", "--files" }, nil, function(_, reason)
      later = reason
    end)
    vim.wait(5000, function()
      return later ~= nil
    end, 5)
    H.contains(tostring(later), "ripgrep (rg) not found", "rg.run_async")
    local _, errors = require("insights.symbols.rg_index").build(require("insights.config").get())
    H.contains(table.concat(errors), "ripgrep (rg) not found", "the symbol index")
    H.eq(#started, 0, "nothing is started")
    H.falsy(require("insights.imports.graph").available("rg"), "graph: same answer for a layout")
  end)

  uv.spawn = spawn
  vim.o.shell, vim.env.PATH = shell, path
  vim.env.NoDefaultCurrentDirectoryInExePath = guard
  vim.fn.chdir(cwd)
  cleanup()
  if not done then
    error(e, 0)
  end
end
