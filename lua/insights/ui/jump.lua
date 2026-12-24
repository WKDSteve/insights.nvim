---@module 'insights.ui.jump'
---@brief From a report line (`path:line  ...`) to the place in the file, for the scratch view and the pickers.
local M = {}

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

---`text` on one line, its line breaks shown as `\n`: a Lua long string is one entry, and a buffer line or a picker
---row cannot hold a line break (`nvim_buf_set_lines` raises).
---@param text string
---@return string
function M.one_line(text)
  return (text:gsub("\r?\n", "\\n"))
end

return M
