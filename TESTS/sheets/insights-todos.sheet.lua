-- Feature sheet: every annotation comment of the project into the quickfix list (ripgrep searches the project);
-- without snacks, telescope or fzf-lua the report goes to quickfix.
return {
  id = "insights.todos",
  feature = "insights.todos",
  task = "insights.nvim/performance-pruefung-luecken-schliessen-katalog-feature-shee",
  title = ":Insights todos puts the TODO of a small project into the quickfix list",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      lua = [[vim.fn.executable("rg") == 1]],
      reason = "ripgrep is not installed (the scans use it)",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua"); _G.boot(); vim.fn.setqflist({})]],
    },
    { keys = ":Insights todos<CR>" },
    {
      wait = [[#vim.fn.getqflist() == 1 and vim.fn.getqflist()[1].text:find("handle the empty case", 1, true) ~= nil]],
      timeout = 8000,
      note = "todos puts the one TODO into quickfix",
    },
    {
      expect = [[(function()
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
          if vim.fn.getwininfo(win)[1].quickfix == 1 then
            return win ~= vim.api.nvim_get_current_win()
          end
        end
        return false
      end)()]],
      note = "and opens the quickfix window without the focus",
    },
  },
  manual = { "`:Insights todos ui` opens a picker (snacks, telescope, fzf)" },
}
