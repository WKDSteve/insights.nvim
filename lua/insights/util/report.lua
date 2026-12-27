---@module 'insights.util.report'
---@brief Write a report file: the one that is there stays until the new one is complete.

--- Write report lines to a file (directory created as needed), through a file beside it that is renamed over it.
---@param lines string[]
---@param out_path string|nil
---@return boolean ok
---@return string|nil err
return function(lines, out_path)
  if not out_path or out_path == "" then
    return false, "no output_file configured"
  end
  -- CRLF on Windows, as a file written in text mode has it
  local eol = vim.fn.has("win32") == 1 and "\r\n" or "\n"
  local write = require("lib.nvim.fs.write.atomic")
  return write(out_path, table.concat(lines, eol), { mkdirp = true })
end
