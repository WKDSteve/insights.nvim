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
  return file, tonumber(lnum)
end

return M
