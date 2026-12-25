---@module 'insights.ui.jump'
---@brief From a report line (`path:line  ...`) to the place in the file, for the scratch view and the pickers.
local M = {}

local notify = require("insights.util.notify").create("[insights.ui.jump]")

---The place a report line names. The path ends at the first `:<digits>`, not at the first colon: an absolute Windows
---path has a colon of its own (`E:\...`), and elsewhere a file name may have one.
---@param line string
---@return string|nil file
---@return integer|nil lnum
function M.parse(line)
  local file, lnum = line:match("^(.-):(%d+)")
  if not file or file == "" then
    return nil, nil
  end
  -- The smells report indents its lines; a name that really starts with a space wins.
  if file:find("^%s") and vim.fn.filereadable(file) == 0 then
    file = vim.trim(file)
  end
  return file, tonumber(lnum)
end

---Open `file` at `lnum`, or at its last line when it is shorter by now (a cached index, a file edited since).
---@param file string
---@param lnum integer
function M.open(file, lnum)
  require("lib.nvim.buffer.open_literal")(file)
  local last = vim.api.nvim_buf_line_count(0)
  vim.api.nvim_win_set_cursor(0, { math.max(1, math.min(lnum, last)), 0 })
end

---`M.open` for a picker that stays on screen while another window is entered: the file is opened in the window that is
---current now, relative to the directory it has now. Once that one is closed or shows another buffer nothing is opened.
---@return fun(file: string, lnum: integer)
function M.from_here()
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local cwd = vim.fn.getcwd()
  return function(file, lnum)
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
      notify.warn(
        ("the window was closed or shows another file by now, not opened: %s:%d"):format(file, lnum)
      )
      return
    end
    vim.api.nvim_set_current_win(win)
    if vim.fn.getcwd() ~= cwd and vim.fn.filereadable(cwd .. "/" .. file) == 1 then
      file = cwd .. "/" .. file
    end
    M.open(file, lnum)
  end
end

---`text` on one line, its line breaks shown as `\n`: a Lua long string is one entry, and a buffer line or a picker
---row cannot hold a line break (`nvim_buf_set_lines` raises).
---@param text string
---@return string
function M.one_line(text)
  return (text:gsub("\r?\n", "\\n"))
end

return M
