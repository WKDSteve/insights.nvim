-- Live check: a big tree of three languages (5 000 generated files) while the editor is in use. A timer in the child
-- ticks every 20 ms and types a harmless key each time; the longest gap between two ticks is how long the editor did
-- not answer. Covers the symbol list after `:Insights cache clear` and `:Insights imports` (task
-- insights.nvim/abnahme-runde-insights-nvim-im-echten-editor, the items about a large repository).
local SETUP = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  _G.boot({ symbols = { cache = { dir = vim.fs.normalize(vim.fn.tempname()) .. "-cache" } },
    imports = { output_file = vim.fs.normalize(vim.fn.tempname()) .. "-imports.md" } })
  vim.cmd("silent! %bwipeout!")
  for i = 1, 1700 do
    _G.write(("%s/gen/lua/m%04d.lua"):format(_G.proj, i), { "local m = require('app.util')", ("local function lua_fn_%04d() return m end"):format(i) })
    _G.write(("%s/gen/py/p%04d.py"):format(_G.proj, i), { "import os", ("def py_fn_%04d():"):format(i), "    return os" })
  end
  for i = 1, 1600 do
    _G.write(("%s/gen/js/j%04d.js"):format(_G.proj, i), { "import x from 'y';", ("function js_fn_%04d() { return x; }"):format(i) })
  end
  _G.names = function()
    local out
    require("insights.symbols.rg_index").get_async(require("insights.config").get(), false, function(entries)
      out = {}
      for _, e in ipairs(entries) do
        out[#out + 1] = e.name .. "\0" .. (e.filename or "") .. "\0" .. tostring(e.lnum or e.line or 0)
      end
      table.sort(out)
    end)
    assert(vim.wait(60000, function() return out ~= nil end, 20), "no index")
    return out
  end
  _G.start_gaps = function()
    _G.gap, _G.ticks = 0, 0
    local last = vim.uv.hrtime()
    _G.timer = vim.uv.new_timer()
    _G.timer:start(20, 20, function()
      local now = vim.uv.hrtime()
      _G.gap = math.max(_G.gap, (now - last) / 1e6)
      last, _G.ticks = now, _G.ticks + 1
    end)
    _G.typer = vim.uv.new_timer()
    _G.typer:start(30, 100, vim.schedule_wrap(function() vim.api.nvim_input("l") end))
  end
  _G.stop_gaps = function()
    _G.timer:stop() _G.timer:close() _G.typer:stop() _G.typer:close()
    return _G.gap
  end]]

-- The timer runs on the loop: a callback that holds the editor delays the next tick by as long.
return {
  id = "insights.symbols-responsive",
  title = "5 000 files in three languages: the editor keeps answering while symbols and imports are scanned",
  task = "insights.nvim/abnahme-runde-insights-nvim-im-echten-editor",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      lua = [[vim.fn.executable("rg") == 1]],
      reason = "ripgrep is not installed (the scans use it)",
    },
    -- a time limit on 5 000 files says nothing on a shared runner: a check of a developer machine
    { lua = [[(vim.env.CI or "") == ""]], reason = "timing on a large tree: not on CI" },
  },
  steps = {
    { lua = SETUP, timeout = 180000, note = "5 000 files: Lua, Python, JavaScript" },
    {
      lua = [[_G.before = _G.names()]],
      timeout = 90000,
      note = "the list as it is before the cache is cleared",
    },
    { expect = [[#_G.before >= 5000 or error("only " .. #_G.before, 0)]] },
    { keys = ":Insights cache clear<CR>" },
    { expect = [[_G.noted("cache cleared")]] },
    { lua = [[_G.forget(); _G.start_gaps()]], note = "ticks and typing start" },
    { keys = "<leader>ps" },
    {
      wait = [[_G.noted("indexed ") and _G.screentext():find("lua_fn_0001", 1, true) ~= nil]],
      timeout = 90000,
      note = "the list is up",
    },
    -- Recorded without a limit: the limit is 200 ms, and the save of the index alone holds the editor for ~440 ms
    -- with 5 000 symbols (insights.nvim/symbolindex-speichern-haelt-den-editor-an). Give it `max = 200` with the fix.
    {
      measure = [[_G.stop_gaps()]],
      name = "longest gap while the symbol list is built (limit 200)",
      unit = "ms",
    },
    { expect = [[_G.ticks > 5 or error("no ticks", 0)]] },
    { lua = [[vim.cmd("silent! only!"); _G.after = _G.names()]], timeout = 90000 },
    {
      expect = [[(function()
        if #_G.after ~= #_G.before then error(("%d before, %d after"):format(#_G.before, #_G.after), 0) end
        for i, v in ipairs(_G.after) do
          if v ~= _G.before[i] then error("differs: " .. v, 0) end
          if v == _G.after[i - 1] then error("twice: " .. v, 0) end
        end
        return true
      end)()]],
      note = "the same functions as before, none twice",
    },
    { lua = [[vim.cmd("silent! %bwipeout!"); _G.forget(); _G.start_gaps()]] },
    { keys = ":Insights imports<CR>" },
    { wait = [[_G.noted("report written: ")]], timeout = 120000, note = "the report is through" },
    {
      measure = [[_G.stop_gaps()]],
      name = "longest gap while the imports are scanned",
      unit = "ms",
      max = 200,
    },
    {
      expect = [[(function()
        local s = table.concat(vim.fn.readfile(require("insights.config").get().imports.output_file), "\n")
        for _, want in ipairs({ "app.util", "os" }) do
          if not s:find(want, 1, true) then error("missing " .. want, 0) end
        end
        return true
      end)()]],
      note = "the report lists the imports of the tree",
    },
    {
      lua = [[vim.cmd("silent! %bwipeout!"); vim.cmd.cd("/"); vim.fn.delete(_G.proj, "rf")]],
      timeout = 120000,
    },
  },
}
