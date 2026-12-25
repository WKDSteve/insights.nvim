---@module 'insights.ui.asked'
---@brief Whether a picker may still open where it was asked for.
local M = {}

local notify = require("insights.util.notify").create("[insights]")

---@internal
---Whether the current window shows an earlier result of this plugin: a scratch report, or the quickfix list of
---`:Insights todos` or `:Insights conflicts`. Reading that is not moving on.
---@return boolean
local function in_own_result()
  if vim.b.insights_scratch == true then
    return true
  end
  local info = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
  if not info or info.quickfix ~= 1 or info.loclist == 1 then
    return false
  end
  local title = vim.fn.getqflist({ title = 0 }).title
  return title == "Insights: git conflicts" or title:find("^Todos .*%d+ found$") ~= nil
end

---Where a list is asked for, for `still_there` once its scan is through.
---@return Insights.Scratch.Asked
function M.here()
  return {
    win = vim.api.nvim_get_current_win(),
    buf = vim.api.nvim_get_current_buf(),
    mode = vim.api.nvim_get_mode().mode:sub(1, 1),
  }
end

---@internal
---Whether the window that asked still shows its buffer, or a report of this plugin that opened in its place.
---@param asked Insights.Scratch.Asked
---@return boolean
local function window_kept(asked)
  if not vim.api.nvim_win_is_valid(asked.win) then
    return false
  end
  local buf = vim.api.nvim_win_get_buf(asked.win)
  return buf == asked.buf or vim.b[buf].insights_scratch == true
end

---A picker takes the focus and cannot wait in a hidden buffer as a report does (`insights.ui.scratch`): once the user is
---in another window or buffer, or in a mode entered since (the picker would take the keys typed there), it stays closed,
---and they are told the command that opens it. A result of this plugin does not count as another window or buffer. From
---one in another window the focus goes back to the window that asked, so that a pick opens there.
---@param asked Insights.Scratch.Asked|nil
---@param found string    what there is to show, e.g. "Symbols (cwd functions) — 12 found"
---@param command string  the command that opens it, e.g. "Insights symbols cwd functions fzf"
---@return boolean
function M.still_there(asked, found, command)
  if not asked then
    return true
  end
  local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
  if (mode == "n" or mode == asked.mode) and window_kept(asked) then
    if vim.api.nvim_get_current_win() == asked.win then
      return true
    end
    if in_own_result() then
      vim.api.nvim_set_current_win(asked.win)
      return true
    end
  end
  notify.info(("%s, list not opened since you moved on, `:%s` opens it"):format(found, command))
  return false
end

return M
