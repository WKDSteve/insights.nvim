---@module 'insights.ui.asked'
---@brief Whether a picker may still open where it was asked for.
local M = {}

local notify = require("insights.util.notify").create("[insights]")

---A picker takes the focus and cannot wait in a hidden buffer as a report does (`insights.ui.scratch`): once the user is
---in another window or buffer it stays closed, and they are told the command that opens it.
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
  notify.info(("%s, list not opened since you moved on, `:%s` opens it"):format(found, command))
  return false
end

return M
