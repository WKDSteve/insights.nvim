-- Feature sheet: the metrics report of a larger folder is built in the background. The progress is told (without
-- fidget.nvim as a notification), keys still work meanwhile, `--stop` ends the analysis without a report,
-- and a second run is finished with one.
return {
  id = "insights.metrics-background",
  feature = "insights.metrics",
  title = ":Insights metrics shows its progress, leaves the editor usable and can be stopped",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      lua = [[vim.fn.executable("rg") == 1]],
      reason = "ripgrep is not installed (the scans use it)",
    },
  },
  steps = {
    { lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua"); _G.boot()]] },
    {
      lua = [[
        local body = {}
        for i = 1, 60 do
          body[#body + 1] = ("local function f%d(a) if a then return a + %d end end"):format(i, i)
        end
        for i = 1, 800 do
          _G.write(("%s/lua/many/m%d.lua"):format(_G.proj, i), body)
        end
        -- short slices: the analysis is still going while the steps below look at it, also on a fast machine
        require("insights.metrics").SLICE_MS = 1
        vim.cmd("edit! " .. vim.fn.fnameescape(_G.proj .. "/lua/many/m1.lua"))
      ]],
    },
    { keys = ":Insights metrics<CR>" },
    {
      wait = [[_G.noted("reading files")]],
      timeout = 20000,
      note = "the progress names what is being done",
    },
    { keys = "5G" },
    {
      expect = [[vim.api.nvim_win_get_cursor(0)[1] == 5 and require("insights.metrics").is_running()]],
      note = "a key moves the cursor while the analysis is running",
    },
    { keys = ":Insights metrics --stop<CR>" },
    {
      wait = [[_G.noted("metrics stopped") and not require("insights.metrics").is_running()]],
      timeout = 5000,
      note = "--stop ends it and says so",
    },
    { lua = [[_G.forget(); vim.wait(500)]] },
    { expect = [[not _G.noted("reading files")]], note = "no progress is told after the stop" },
    {
      expect = [[vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "m1.lua"]],
      note = "no report was opened",
    },
    { lua = [[require("insights.metrics").SLICE_MS = 50]] },
    { keys = ":Insights metrics<CR>" },
    {
      wait = [[vim.api.nvim_buf_get_name(0):find("Metrics", 1, true) ~= nil]],
      timeout = 60000,
      note = "the next run opens its report",
    },
    {
      expect = [[_G.screentext():find("Lua files analyzed: 803", 1, true)]],
      note = "with every file of the folder",
    },
  },
  judge = {
    "with your own config, the progress is easy to see and does not cover the text being edited",
  },
}
