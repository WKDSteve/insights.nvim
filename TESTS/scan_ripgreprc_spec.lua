-- TESTS/scan_ripgreprc_spec.lua -- the user's ripgrep configuration file is for their shell, not for the scans.
-- The real rg runs, with a RIPGREP_CONFIG_PATH that would change every answer.

return function(H)
  if vim.fn.executable("rg") ~= 1 then
    print("n/a  ripgrep (rg) is not installed")
    return
  end
  local config = require("insights.config")
  local rg = require("insights.scan.rg")

  local dir, cleanup = H.fixture("ripgreprc")
  local before, real_env = vim.fn.getcwd(), vim.env.RIPGREP_CONFIG_PATH
  vim.fn.writefile(
    { 'local a = require("mod.a")', "-- TODO: one", "-- TODO: two", "function a.go() end" },
    dir .. "/a.lua"
  )
  vim.fn.writefile({ "<template>", "  <Lost />", "</template>" }, dir .. "/Page.vue")
  -- Only files of one byte, and no line numbers.
  vim.fn.writefile({ "--max-filesize=1", "--no-line-number" }, dir .. "/ripgreprc")

  local ok_body, err_body = pcall(function()
    config.setup({ symbols = { cache = { enabled = false } }, imports = { output_file = "" } })
    vim.env.RIPGREP_CONFIG_PATH = dir .. "/ripgreprc"
    vim.fn.chdir(dir)

    local lines = rg.exec_sync(rg.build_cmd("TODO", { "lua" }, { cwd = dir }))
    H.eq(#lines, 2, "a search finds both lines")
    H.contains(lines[1] or "", "a.lua:2:", "with their numbers")
    H.eq(#rg.exec_sync(rg.build_files_cmd({ "lua" }, { cwd = dir })), 1, "the listing has the file")

    local prefiltered
    local real_sync = rg.exec_sync
    rg.exec_sync = function(cmd)
      local out, code = real_sync(cmd)
      prefiltered = #out
      return out, code
    end
    local ok_imports, data = pcall(require("insights.imports").scan_cwd)
    rg.exec_sync = real_sync
    H.ok(ok_imports, tostring(data))
    H.eq(prefiltered, 1, "the import scan's own command finds the file too")
    H.eq(#data.entries, 1, "and its import")

    local out = {}
    local stdout = io.stdout
    io.stdout = { -- luacheck: ignore 122
      write = function(_, ...)
        out[#out + 1] = table.concat({ ... })
      end,
    }
    local ok_cli, code = pcall(require("insights.cli").run, { "unimported", "--root=" .. dir })
    io.stdout = stdout -- luacheck: ignore 122
    H.ok(ok_cli, tostring(code))
    H.contains(table.concat(out), "<Lost>", "and the command line lists the files itself")
  end)

  vim.env.RIPGREP_CONFIG_PATH = real_env
  vim.fn.chdir(before)
  config.setup({})
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
