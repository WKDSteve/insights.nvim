---@module 'insights.imports.index'
---@brief The last full import scan, kept so a lookup does not have to repeat
--- it. Nothing scans *for* the index -- it is a by-product of scans that
--- already happen. `get` never builds and never scans (a cold index answers
--- `nil`); `put` marks it fresh, a write marks it `stale` rather than dropping
--- it. See docs/FEATURES/CODE-INSPECTION.md ("the scan is remembered...") for
--- the scan-cost benchmarks and the full rationale.

local M = {}

---@class Insights.ImportIndex.Entry
---@field data ImportData
---@field built_at integer # `os.time()` when the scan finished
---@field stale boolean # a buffer was written since

---@type table<string, Insights.ImportIndex.Entry>
local _by_cwd = {}

---@type boolean Guard for the invalidation autocmd; module-local, not global.
local _hooked = false

---@type integer Writes seen so far, see `begin`.
local _writes = 0

---@internal
--- Normalise a directory to the shape `vim.fn.getcwd()` hands back, so a
--- caller passing a path with backslashes or a trailing slash finds the entry
--- a scan left.
---@param dir string|nil
---@return string
local function key(dir)
  local d = tostring(dir or vim.fn.getcwd())
  return (d:gsub("\\", "/"):gsub("/+$", ""))
end

---@internal
--- Mark every entry stale on the next write, and count the writes for the scans that are running.
---
--- Every entry rather than the written file's own project: a session has one
--- working directory in practice, and deciding which tree a path belongs to
--- would be a second copy of the walk this module exists to avoid. Marking
--- too much is cheap here -- the flag is reported, not acted on.
---
--- Created the first time something is stored rather than at load: a session
--- that never scans should not carry an autocmd for an index it does not have.
---@return nil
local function hook_invalidation()
  if _hooked then
    return
  end
  _hooked = true
  local group = vim.api.nvim_create_augroup("InsightsImportIndex", { clear = true })
  local function mark_stale()
    _writes = _writes + 1
    for _, entry in pairs(_by_cwd) do
      entry.stale = true
    end
  end
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    desc = "insights: mark the import index stale",
    callback = mark_stale,
  })
  -- fileops.nvim creates, renames, moves, copies and deletes files outside any buffer, so no write
  -- tells the index that the files it lists changed. Only the event's name is used: without fileops.nvim
  -- it never fires. Marking is all that happens here -- the rescan stays with whoever asks next
  -- (`:Insights imports reverse`), so a bulk rename of fifty files costs fifty assignments, not a scan.
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "FileopsChanged",
    desc = "insights: mark the import index stale after a file operation",
    callback = mark_stale,
  })
end

--- To be called when a scan starts; `put` takes the answer. A file written while the scan runs may have been read
--- before that, so the result is stale from the beginning.
---@return integer
function M.begin()
  hook_invalidation()
  return _writes
end

--- Remember the result of a full scan.
---@param cwd string|nil defaults to the current working directory
---@param data ImportData
---@param begun integer|nil what `begin` answered, for a scan the editor did not wait for
---@return nil
function M.put(cwd, data, begun)
  if type(data) ~= "table" then
    return
  end
  hook_invalidation()
  local stale = begun ~= nil and begun ~= _writes
  _by_cwd[key(cwd)] = { data = data, built_at = os.time(), stale = stale }
end

--- The remembered scan for `cwd`, or nil when there has not been one.
---
--- **Never builds.** A caller that needs an answer either accepts nil or
--- scans on its own account, and the difference between those two is the
--- whole reason this module exists.
---@param cwd string|nil defaults to the current working directory
---@return Insights.ImportIndex.Entry|nil
function M.get(cwd)
  return _by_cwd[key(cwd)]
end

--- Forget everything. Tests, and anything that changes what a scan would find
--- in a way a write does not describe.
---@return nil
function M.forget()
  _by_cwd = {}
end

return M
