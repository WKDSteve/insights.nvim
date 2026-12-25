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

---A picker takes the focus and cannot wait in a hidden buffer as a report does (`insights.ui.scratch`): once the user is
---in another window or buffer it stays closed, and they are told the command that opens it. From an earlier result of
---this plugin the focus goes back to the window that asked, so that a pick opens there.
---@param asked Insights.Scratch.Asked|nil
---@param found string    what there is to show, e.g. "Symbols (cwd functions) — 12 found"
---@param command string  the command that opens it, e.g. "Insights symbols cwd functions fzf"
---@return boolean
function M.still_there(asked, found, command)
  if
    not asked
    or (vim.api.nvim_get_current_win() == asked.win and vim.api.nvim_get_current_buf() == asked.buf)
  then
    return true
  end
  if
    vim.api.nvim_win_is_valid(asked.win)
    and vim.api.nvim_win_get_buf(asked.win) == asked.buf
    and in_own_result()
  then
    vim.api.nvim_set_current_win(asked.win)
    return true
  end
  notify.info(("%s, list not opened since you moved on, `:%s` opens it"):format(found, command))
  return false
end

return M
