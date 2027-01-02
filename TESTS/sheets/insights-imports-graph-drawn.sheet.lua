-- Live check: `:Insights imports graph` with the real Graphviz and images.nvim. A headless child draws no pictures, so
-- this is a pty sheet (testing.nvim docs/SHEETS.md "Pty sheets"): the terminal UI's byte stream must hold the OSC 1337
-- image sequence that images.nvim writes. ConPTY passes that one on, so it runs on Windows too. The other graph sheet
-- (insights-imports-graph) stands in for `dot` and has no images.nvim; this one needs both and is a reported skip without.
local ADD_IMAGES = [[function()
    local env = vim.env.IMAGES_NVIM_DIR
    local data = vim.env.LOCALAPPDATA and (vim.env.LOCALAPPDATA .. "/nvim-data") or "~/.local/share/nvim"
    local places = (env and env ~= "") and { env }
      or { ".deps/images.nvim", "../images.nvim", vim.fn.expand(data) .. "/lazy/images.nvim" }
    for _, dir in ipairs(places) do
      if vim.fn.isdirectory(dir .. "/lua") == 1 then
        vim.opt.rtp:append(vim.fs.normalize(vim.fn.fnamemodify(dir, ":p")))
        return true
      end
    end
    return false
  end]]

return {
  id = "insights.imports-graph-drawn",
  title = ":Insights imports graph draws the graph in the terminal with images.nvim",
  task = "insights.nvim/abnahme-runde-insights-nvim-im-echten-editor",
  engine = "pty",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim before 0.12 draws no pictures" },
    {
      lua = [[vim.fn.executable("rg") == 1]],
      reason = "ripgrep is not installed (the scans use it)",
    },
    { lua = [[vim.fn.executable("dot") == 1]], reason = "Graphviz (dot) is not on PATH" },
    {
      lua = [[(]] .. ADD_IMAGES .. [[)()]],
      reason = "images.nvim is not to be found (.deps, ../, lazy directory)",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
      assert((]]
        .. ADD_IMAGES
        .. [[)())
      require("images").setup({ deps_popup = false, display = { terminal_probe = false, assume_supported = true } })
      _G.boot()
      _G.loud = {}
      local capture = vim.notify
      vim.notify = function(msg, level, ...)
        if level and level >= vim.log.levels.WARN then _G.loud[#_G.loud + 1] = tostring(msg) end
        return capture(msg, level, ...)
      end]],
      note = "the small project, images.nvim set up for a terminal that draws",
    },
    { keys = ":Insights imports graph<CR>" },
    {
      stream = [[\e]1337;File=]],
      timeout = 30000,
      note = "the image sequence arrives in the terminal",
    },
    -- with images.nvim the plugin shows the picture and says nothing; the PNG is the proof of what was drawn
    {
      wait = [[vim.fn.getfsize(vim.fn.glob(vim.fn.stdpath("cache") .. "/insights/graph/*-imports.png", true, true)[1] or "") > 100]],
      timeout = 15000,
      note = "the PNG of the graph is there",
    },
    {
      expect = [[#_G.loud == 0 or error(table.concat(_G.loud, " | "), 0)]],
      note = "no message of level WARN or above",
    },
  },
  manual = {
    "In WezTerm or iTerm2: the picture of the graph is readable",
  },
}
