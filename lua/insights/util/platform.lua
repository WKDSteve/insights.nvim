---@module 'insights.util.platform'
--- Cross-platform helpers: OS detection, path joining, shell execution and
--- clipboard access, delegating to lib.nvim where available.
local M = {}

---@return boolean
function M.is_windows()
  return require("lib.nvim.cross.platform.is_windows")()
end

---@param parts string[]
---@return string
function M.joinpath(parts)
  local sep = M.is_windows() and "\\" or "/"
  return table.concat(parts, sep)
end

---Run a shell command asynchronously.
---Callback receives (success: boolean, stdout: string, stderr: string, code: integer).
---
---`cb` runs on the main loop, so `vim.fn.*`, `vim.api.*` and `vim.notify` are
---all safe inside it. `vim.system` delivers its own callback in a fast event
---context, where those raise "must not be called in a fast event context" --
---and every consumer here ends in a notify, which is exactly that. Scheduling
---once in the one place beats each caller remembering.
---@param cmd string
---@param cb fun(success: boolean, stdout: string, stderr: string, code: integer|nil)
function M.run_shell(cmd, cb)
  -- This module's own shell-selection (powershell on Windows, sh -c
  -- elsewhere) duplicated lib.nvim.cross.run.shell()/run() exactly.
  require("lib.nvim.cross.run").run(cmd, function(ok, res)
    local stdout, stderr = res.stdout or "", res.stderr or ""
    -- A process ended by a signal (the OOM killer) arrives as exit code 0 with `signal` set: a half-written archive
    -- or listing, not a result.
    local signal = res.signal or 0
    if signal ~= 0 then
      ok = false
      stderr = stderr ~= "" and stderr or ("killed by signal " .. signal)
    end
    vim.schedule(function()
      cb(ok, stdout, stderr, res.code)
    end)
  end)
end

---Copy text to system clipboard. Without `on_done` it waits and returns true
---on success. With `on_done` it does not wait for the clipboard tool: nil is
---returned and `on_done(ok)` comes later, also with a lib.nvim that has no
---callback form (that one copies synchronously).
---@param text string
---@param on_done? fun(ok: boolean)
---@return boolean|nil
function M.copy_to_clipboard(text, on_done)
  local copy = require("lib.nvim.cross.copy_to_clipboard")
  if not on_done then
    return copy(text)
  end
  -- The callback form answers nil; a boolean means an older lib.nvim ignored the callback.
  local answered = copy(text, on_done)
  if type(answered) == "boolean" then
    vim.schedule(function()
      on_done(answered)
    end)
  end
  return nil
end

return M
