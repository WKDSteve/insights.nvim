-- Live check: the pickers of :Insights with the real telescope.nvim and fzf-lua (task
-- insights.nvim/abnahme-runde-insights-nvim-im-echten-editor, the picker items of its first part). The other sheets run
-- without a picker plugin and see the scratch fallback; this one puts telescope.nvim, plenary.nvim and fzf-lua (and
-- the `fzf` program) on the runtimepath from the plugin directories of this machine and checks that
-- `<leader>ps` / `<leader>pS`, `:Insights symbols telescope|fzf`, `:Insights imports telescope|fzf` and
-- `:Insights todos telescope|fzf` open the picker of that plugin. Without the plugins or fzf the sheet is a reported
-- skip (n/a). The inline graph (images.nvim in a terminal) is not here: it needs a terminal that draws pictures.
local DEPS = [[function(...)
    for _, name in ipairs({ ... }) do
      local env = vim.env[(name:upper():gsub("[^%w]", "_")) .. "_DIR"]
      local data = vim.env.LOCALAPPDATA and (vim.env.LOCALAPPDATA .. "/nvim-data") or "~/.local/share/nvim"
      local places = (env and env ~= "") and { env } or { ".deps/" .. name, "../" .. name, vim.fn.expand(data) .. "/lazy/" .. name }
      local hit
      for _, dir in ipairs(places) do
        if vim.fn.isdirectory(dir .. "/lua") == 1 then
          hit = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))
          break
        end
      end
      if not hit then
        return false
      end
      vim.opt.rtp:append(hit)
    end
    return true
  end]]
local SETUP = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua"); _G.deps = ]] .. DEPS

-- the filetype of any window: TelescopePrompt for telescope, fzf for fzf-lua's terminal
local function picker_up(ft)
  return ([[(function() for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == %q then return true end
    end return false end)()]]):format(ft)
end

local CLOSE_FZF = [[for _, w in ipairs(vim.api.nvim_list_wins()) do
  local b = vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w)
  if b and vim.bo[b].filetype == "fzf" then pcall(vim.api.nvim_buf_delete, b, { force = true }) end
end]]

local CLOSE =
  [[vim.cmd("stopinsert"); vim.api.nvim_feedkeys(vim.keycode("<Esc><Esc>"), "tx", false)]]

return {
  id = "insights.pickers",
  title = "The pickers of :Insights open with the real telescope.nvim and fzf-lua",
  task = "insights.nvim/abnahme-runde-insights-nvim-im-echten-editor",
  sizes = { { rows = 40, cols = 120 } },
  requires = {
    {
      lua = [[vim.fn.executable("rg") == 1]],
      reason = "ripgrep is not installed (the scans use it)",
    },
    { lua = [[vim.fn.executable("fzf") == 1]], reason = "no fzf program for fzf-lua" },
    {
      lua = [[(]] .. DEPS .. [[)("plenary.nvim", "telescope.nvim", "fzf-lua")]],
      reason = "telescope.nvim, plenary.nvim or fzf-lua is not to be found (.deps, ../, lazy directory)",
    },
  },
  steps = {
    {
      lua = SETUP .. [[; _G.deps("plenary.nvim", "telescope.nvim", "fzf-lua"); _G.boot()]],
      note = "the small project, both pickers installed",
    },
    { keys = "<leader>ps", note = "the telescope key" },
    {
      wait = picker_up("TelescopePrompt"),
      timeout = 20000,
      note = "telescope opens with the functions",
    },
    { lua = CLOSE },
    { wait = [[not (]] .. picker_up("TelescopePrompt") .. [[)]], note = "Esc closes it" },
    { keys = "<leader>pS", note = "the fzf-lua key" },
    { wait = picker_up("fzf"), timeout = 20000, note = "fzf-lua opens" },
    { lua = CLOSE_FZF },
    { wait = [[not (]] .. picker_up("fzf") .. [[)]], timeout = 10000, note = "Esc closes it" },
    { keys = ":Insights symbols telescope<CR>" },
    {
      wait = picker_up("TelescopePrompt"),
      timeout = 20000,
      note = "symbols telescope opens telescope",
    },
    { lua = CLOSE },
    { wait = [[not (]] .. picker_up("TelescopePrompt") .. [[)]] },
    { keys = ":Insights symbols fzf<CR>" },
    { wait = picker_up("fzf"), timeout = 20000, note = "symbols fzf opens fzf-lua" },
    { lua = CLOSE_FZF },
    { wait = [[not (]] .. picker_up("fzf") .. [[)]], timeout = 10000 },
    { keys = ":Insights imports telescope<CR>" },
    {
      wait = picker_up("TelescopePrompt"),
      timeout = 20000,
      note = "imports telescope opens a picker of the imports",
    },
    { lua = CLOSE },
    { wait = [[not (]] .. picker_up("TelescopePrompt") .. [[)]] },
    { keys = ":Insights imports fzf<CR>" },
    { wait = picker_up("fzf"), timeout = 20000, note = "imports fzf opens fzf-lua" },
    { lua = CLOSE_FZF },
    { wait = [[not (]] .. picker_up("fzf") .. [[)]], timeout = 10000 },
    { keys = ":Insights todos telescope<CR>" },
    {
      wait = picker_up("TelescopePrompt"),
      timeout = 20000,
      note = "todos telescope lists the annotations",
    },
    { lua = CLOSE },
    { wait = [[not (]] .. picker_up("TelescopePrompt") .. [[)]] },
    { keys = ":Insights todos fzf<CR>" },
    { wait = picker_up("fzf"), timeout = 20000, note = "todos fzf opens fzf-lua" },
    { lua = CLOSE_FZF },
    { wait = [[not (]] .. picker_up("fzf") .. [[)]], timeout = 10000 },
  },
  judge = {},
  manual = {
    ":Insights imports graph in a terminal that draws pictures: the graph appears inline (images.nvim); needs raw key bytes and the picture protocol (testing.nvim/pty-blaetter-rohe-tastenfolgen-senden-und-den-bytestrom-pruefen)",
  },
}
