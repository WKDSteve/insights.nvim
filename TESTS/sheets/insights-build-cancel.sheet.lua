-- Live check: `<Esc>` on the progress of `:Insights cache build` ends the rg processes and leaves no cache (task
-- insights.nvim/abnahme-runde-insights-nvim-im-echten-editor). The real rg would be through before a key arrives, so the
-- rg passes are replaced by a process that waits: only their argv is changed (`insights.util.start_argv`, which every
-- start goes through), the file listing stays real, and what kills them is the plugin's own cancel. One real process
-- per pass, so that its end can be read from its pid (a `.cmd` stand-in would leave its child behind on Windows).
local SETUP = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  _G.pids = {}
  -- The stand-in has to end on the plugin's kill as rg does. A headless Neovim asleep in `uv.sleep` handles SIGTERM
  -- only after the sleep, so Unix takes `sleep`; Windows kills at once and has none.
  local waiting = { "sleep", "60" }
  if vim.fn.has("win32") == 1 then
    local script = vim.fs.normalize(vim.fn.tempname()) .. "-wait.lua"
    _G.write(script, { "vim.uv.sleep(60000)" })
    waiting = { vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE", "-l", script }
  end
  local real = require("insights.util.start_argv")
  package.loaded["insights.util.start_argv"] = function(argv)
    if argv[1] == "rg" and not vim.tbl_contains(argv, "--files") then
      return vim.deepcopy(waiting)
    end
    return real(argv)
  end
  local spawn = vim.system
  vim.system = function(argv, ...)
    local proc = spawn(argv, ...)
    if argv[1] == waiting[1] and argv[#argv] == waiting[#waiting] then _G.pids[#_G.pids + 1] = proc.pid end
    return proc
  end
  _G.alive = function()
    local n = 0
    for _, pid in ipairs(_G.pids) do
      if vim.uv.kill(pid, 0) == 0 then n = n + 1 end
    end
    return n
  end
  _G.boot({ symbols = { progress_style = "float", cache = { dir = vim.fs.normalize(vim.fn.tempname()) .. "-cache" } } })
  _G.write(_G.proj .. "/app.py", { "def f():", "    return 1" })
  _G.write(_G.proj .. "/app.js", { "function g() { return 1; }" })
  _G.progress_win = function()
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local cfg = vim.api.nvim_win_get_config(w)
      if cfg.relative ~= "" then return w end
    end
  end]]

return {
  id = "insights.build-cancel",
  title = "<Esc> on the progress of :Insights cache build ends rg and writes no cache",
  task = "insights.nvim/abnahme-runde-insights-nvim-im-echten-editor",
  sizes = { { rows = 30, cols = 100 } },
  requires = {
    {
      lua = [[vim.fn.executable("rg") == 1]],
      reason = "ripgrep is not installed (the file listing uses it)",
    },
  },
  steps = {
    { lua = SETUP, note = "the small project, every rg pass waits" },
    { keys = ":Insights cache build<CR>" },
    {
      wait = [[#_G.pids == 3 and _G.alive() == 3]],
      timeout = 15000,
      note = "one pass per language runs (Lua, Python, JavaScript)",
    },
    { wait = [[_G.progress_win() ~= nil]], timeout = 5000, note = "the progress is up" },
    {
      lua = [[vim.api.nvim_set_current_win(_G.progress_win())]],
      note = "the progress is focused, as a person does it",
    },
    { keys = "<Esc>" },
    { wait = [[_G.float_with("Abort it?") ~= nil]], timeout = 5000, note = "it asks first" },
    { keys = "y" },
    { wait = [[_G.noted("symbol index cancelled")]], timeout = 10000, note = "it says so" },
    { wait = [[_G.alive() == 0]], timeout = 10000, note = "no pass is left running" },
    { lua = [[_G.forget()]] },
    {
      expect = [[(function()
        local cfg = require("insights.config").get().symbols
        local variant = require("insights.symbols.rg_index").cache_variant(cfg)
        local st = require("insights.scan.cache").stats(cfg.cache.dir, "symbols", variant)
        return st == nil or error("a cache was written", 0)
      end)()]],
      note = "no cache was written",
    },
    { lua = [[vim.schedule(function() vim.cmd("Insights cache info") end)]] },
    {
      wait = [[_G.float_with("No cache for the current CWD") ~= nil]],
      timeout = 10000,
      note = "cache info says there is none",
    },
    { keys = "<Esc>" },
    { expect = [[_G.alive() == 0]] },
  },
}
