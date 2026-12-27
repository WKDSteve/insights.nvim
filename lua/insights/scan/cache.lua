---@module 'insights.scan.cache'
---@brief Generic JSON cache keyed by CWD sha256.
local M = {}

local uv = vim.uv or vim.loop

local CACHE_VERSION = "1.0.0"

---@internal
---`variant` folds in every parameter besides the CWD that changes what a
---rebuild would produce (e.g. which languages/patterns were scanned) --
---without it, two different configurations of the same directory silently
---share one cache entry and answer each other's question (PERF-46).
---@param dir string
---@param ns  string  namespace slug (e.g. "symbols")
---@param variant string|nil
---@param cwd string|nil  default: the current directory
---@return string
local function cache_path(dir, ns, variant, cwd)
  cwd = cwd or vim.fn.getcwd()
  local hash = vim.fn.sha256(cwd .. "\30" .. (variant or "")):sub(1, 16)
  return dir .. "/" .. ns .. "_" .. hash .. ".json"
end

---@internal
---@param path string
---@return integer|nil
local function get_mtime(path)
  local st = uv.fs_stat(path)
  return st and st.mtime.sec or nil
end

---The most entries a cache may have; a corrupt or hostile file with more is
---rejected outright, not truncated silently, and `save` writes none that `load`
---would refuse. Far above a real project: with the 20000 of before, a large one
---was scanned and written anew on every call and never read back.
---@type integer
M.MAX_ENTRIES = 200000

---@internal
--- A persisted cache is untrusted input (SEC-33): successfully decoding JSON
--- only means the file was well-formed JSON, not that its content matches
--- what this module wrote. `filename` in particular reaches uv.fs_stat
--- below, which raises (rather than returning an error) when handed
--- anything but a string -- a JSON `null` decodes to a still-truthy,
--- still-not-a-string sentinel table, so an unchecked entry crashes the
--- caller instead of falling back to a rebuild the way every other invalid
--- cache does.
---
--- Rejects the whole cache on the first bad entry, the same all-or-nothing
--- invalidation this module already applies to a version/cwd/TTL mismatch,
--- rather than trying to salvage individual entries -- which would need its
--- own trust boundary.
---@param entries any
---@return boolean ok
---@return string|nil reason
local function validate_entries(entries)
  if type(entries) ~= "table" then
    return false, "entries is not a table"
  end
  local n = 0
  for i, ie in ipairs(entries) do
    n = n + 1
    if n > M.MAX_ENTRIES then
      return false, string.format("entry count exceeds cap (%d)", M.MAX_ENTRIES)
    end
    if type(ie) ~= "table" or type(ie.entry) ~= "table" then
      return false, string.format("entry %d is malformed", i)
    end
    local filename = ie.entry.filename
    if type(filename) ~= "string" or filename == "" then
      return false, string.format("entry %d has a non-string filename", i)
    end
    if ie.entry.lnum ~= nil and type(ie.entry.lnum) ~= "number" then
      return false, string.format("entry %d has a non-number lnum", i)
    end
    if ie.entry.col ~= nil and type(ie.entry.col) ~= "number" then
      return false, string.format("entry %d has a non-number col", i)
    end
    if ie.file_mtime ~= nil and type(ie.file_mtime) ~= "number" then
      return false, string.format("entry %d has a non-number file_mtime", i)
    end
  end
  return true, nil
end

---Load cached entries if valid; returns (entries|nil, reason_string|nil).
---@param dir string   cache directory
---@param ns  string   namespace slug
---@param ttl_seconds integer
---@param variant string|nil  see `cache_path`
---@return table[]|nil, string|nil
function M.load(dir, ns, ttl_seconds, variant)
  local path = cache_path(dir, ns, variant)
  local decoded, read_err = require("lib.nvim.fs.json").read(path)
  if not decoded then
    return nil, read_err or "no cache file"
  end

  if decoded.version ~= CACHE_VERSION then
    return nil, "version mismatch"
  end
  if decoded.cwd ~= vim.fn.getcwd() then
    return nil, "different CWD"
  end
  -- `type(...) == "number"` first: a mistyped symbols.cache.ttl_seconds
  -- (string, bool, ...) must degrade to "never expire" here rather than
  -- crash this comparison (ERR-22).
  if type(ttl_seconds) == "number" and ttl_seconds > 0 then
    if type(decoded.indexed_at) ~= "number" then
      return nil, "corrupt cache: indexed_at is not a number"
    end
    local age = os.time() - decoded.indexed_at
    if age > ttl_seconds then
      return nil, string.format("expired (%ds old, TTL %ds)", age, ttl_seconds)
    end
  end

  local entries = decoded.entries or {}
  local entries_ok, entries_err = validate_entries(entries)
  if not entries_ok then
    return nil, "corrupt cache: " .. entries_err
  end

  -- Check file mtimes for invalidation; each file is asked once, however many entries it has.
  local mtimes = {}
  for _, ie in ipairs(entries) do
    local file = ie.entry and ie.entry.filename or ""
    if mtimes[file] == nil then
      mtimes[file] = get_mtime(file) or false
    end
    local cur = mtimes[file]
    if not cur or (ie.file_mtime and cur > ie.file_mtime) then
      return nil, "source files changed"
    end
  end

  local result = {}
  for _, ie in ipairs(entries) do
    result[#result + 1] = ie.entry
  end
  return result, nil
end

---Save entries to cache.
---@param dir string
---@param ns  string
---@param entries table[]  must each have a `.filename` field
---@param variant string|nil  see `cache_path`
---@param scan { cwd?: string, started_at?: integer }|nil  the directory the entries were scanned in and when that
---scan began (`os.time()`), for a scan that ran while the editor took input
---@return boolean, string|nil
function M.save(dir, ns, entries, variant, scan)
  local cwd = scan and scan.cwd or vim.fn.getcwd()
  if #entries > M.MAX_ENTRIES then
    -- The file of an earlier, smaller index would answer in its place.
    uv.fs_unlink(cache_path(dir, ns, variant, cwd))
    return false, string.format("%d entries, the cache holds %d", #entries, M.MAX_ENTRIES)
  end
  local started_at = scan and scan.started_at
  local index_entries = {}
  for _, e in ipairs(entries) do
    local mtime = get_mtime(e.filename) or os.time()
    -- Written since the scan began: rg may have read the version before. Recorded as older than it is, so the next
    -- load finds it changed.
    if started_at and mtime >= started_at then
      mtime = started_at - 1
    end
    index_entries[#index_entries + 1] = {
      entry = e,
      file_mtime = mtime,
      indexed_at = os.time(),
    }
  end

  local blob = {
    version = CACHE_VERSION,
    indexed_at = os.time(),
    cwd = cwd,
    entries = index_entries,
  }

  local path = cache_path(dir, ns, variant, cwd)
  return require("lib.nvim.fs.json").write(path, blob)
end

---Delete cache file for current CWD.
---@param dir string
---@param ns  string
---@param variant string|nil  see `cache_path`
---@return boolean, string|nil
function M.clear(dir, ns, variant)
  local path = cache_path(dir, ns, variant)
  -- `fs_unlink` does not raise: it answers `nil, message, name`. A file that is not there is already cleared.
  local ok, removed, err, errname = pcall(uv.fs_unlink, path)
  if not ok then
    return false, tostring(removed)
  end
  if not removed and errname ~= "ENOENT" then
    return false, tostring(err)
  end
  return true, nil
end

---Return cache stats, or (nil, reason) if there is none to report -- `reason`
---distinguishes "no cache file" from "cache file present but unreadable/
---corrupt", the same way `M.load` already does.
---@param dir string
---@param ns  string
---@param variant string|nil  see `cache_path`
---@return table|nil
---@return string|nil
function M.stats(dir, ns, variant)
  local path = cache_path(dir, ns, variant)
  local file_stat = uv.fs_stat(path)
  if not file_stat then
    return nil, "no cache file"
  end
  local decoded, read_err = require("lib.nvim.fs.json").read(path)
  if not decoded then
    return nil, read_err or "unreadable cache file"
  end
  if type(decoded.indexed_at) ~= "number" or type(decoded.entries) ~= "table" then
    return nil, "corrupt cache"
  end
  return {
    version = decoded.version,
    indexed_at = decoded.indexed_at,
    cwd = decoded.cwd,
    entry_count = #decoded.entries,
    size_bytes = file_stat and file_stat.size or 0,
    path = path,
  }
end

return M
