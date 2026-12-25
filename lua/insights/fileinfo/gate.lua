---@module 'insights.fileinfo.gate'
--- Whether `fileinfo.enable` lets `:Insights fileinfo` and its key run. A module
--- of its own so that asking does not load the float. The Lua API
--- (`show_fileinfo`) does not ask: it is not switched off by that key.
local M = {}

---Warns when the feature is off.
---@return boolean
function M.allowed()
  local cfg = require("insights.config").get()
  if cfg.fileinfo and cfg.fileinfo.enable then
    return true
  end
  require("insights.util.notify")
    .create("[insights]")
    .warn("fileinfo feature is disabled (set fileinfo.enable = true in setup)")
  return false
end

return M
