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

---The longest `save_async` works before it gives the editor back its turn.
local SLICE_NS = 10 * 1000 * 1000

---Per cache file: counted up by every save and clear, so that a `save_async` still under way knows it is outdated.
---@type table<string, integer>
local generation = {}

---@internal
---@param path string
---@return integer
local function supersede(path)
  generation[path] = (generation[path] or 0) + 1
  return generation[path]
end

---@internal
---What a save works on, or the reason there is nothing to write. Either way a save under way is outdated.
---@param dir string
---@param ns string
---@param entries table[]
---@param variant string|nil
---@param scan { cwd?: string, started_at?: integer }|nil
---@return table|nil job
---@return string|nil err
local function new_job(dir, ns, entries, variant, scan)
  local cwd = scan and scan.cwd or vim.fn.getcwd()
  local path = cache_path(dir, ns, variant, cwd)
  local gen = supersede(path)
  if #entries > M.MAX_ENTRIES then
    -- The file of an earlier, smaller index would answer in its place.
    uv.fs_unlink(path)
    return nil, string.format("%d entries, the cache holds %d", #entries, M.MAX_ENTRIES)
  end
  return {
    entries = entries,
    started_at = scan and scan.started_at,
    cwd = cwd,
    path = path,
    gen = gen,
    index = {},
    mtimes = {},
  }
end

---@internal
---Record the mtime of the next entries' files, up to `deadline` (`uv.hrtime`), or all of them without one.
---@param job table
---@param deadline integer|nil
---@return boolean done  every entry is in
local function index_entries(job, deadline)
  local entries, index, mtimes, started_at = job.entries, job.index, job.mtimes, job.started_at
  for i = #index + 1, #entries do
    local e = entries[i]
    local mtime = mtimes[e.filename]
    if not mtime then
      mtime = get_mtime(e.filename) or os.time()
      -- Written since the scan began: rg may have read the version before. Recorded as older than it is, so the next
      -- load finds it changed.
      if started_at and mtime >= started_at then
        mtime = started_at - 1
      end
      mtimes[e.filename] = mtime
    end
    index[i] = { entry = e, file_mtime = mtime, indexed_at = os.time() }
    if deadline and uv.hrtime() >= deadline then
      return i == #entries
    end
  end
  return true
end

---@internal
---Encode and write the whole index, atomically: a temp file beside it, then a rename.
---`vim.json` encodes: lib.nvim's own encoder held the editor ten times as long on a large index.
---@param job table
---@return boolean ok
---@return string|nil err
local function write_index(job)
  local ok_encode, encoded = pcall(vim.json.encode, {
    version = CACHE_VERSION,
    indexed_at = os.time(),
    cwd = job.cwd,
    entries = job.index,
  })
  if not ok_encode then
    return false, "encode failed: " .. tostring(encoded)
  end
  local ok, err = require("lib.nvim.fs.write.atomic")(
    job.path,
    encoded .. "\n",
    { mkdirp = true, tmp_name = require("lib.nvim.fs.json").tmp_path }
  )
  if ok then
    return true, nil
  end
  return false, "write failed: " .. tostring(err)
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
  local job, err = new_job(dir, ns, entries, variant, scan)
  if not job then
    return false, err
  end
  index_entries(job)
  return write_index(job)
end

---`save` without holding the editor: the files are asked for their mtime in slices, one per turn of the event loop,
---and the write has a turn of its own. `done(ok, err)` runs on the main loop. A later save or a `clear` of the same
---cache makes this one write nothing (it reports ok). Quitting before it is through writes nothing either: the
---cache is either whole or not there.
---@param dir string
---@param ns  string
---@param entries table[]  see `save`
---@param variant string|nil
---@param scan { cwd?: string, started_at?: integer }|nil
---@param done fun(ok: boolean, err: string|nil)
function M.save_async(dir, ns, entries, variant, scan, done)
  local job, err = new_job(dir, ns, entries, variant, scan)
  if not job then
    return done(false, err)
  end
  local indexed = false
  local function step()
    if generation[job.path] ~= job.gen then
      return done(true, nil)
    end
    local ok, a, b = pcall(function()
      if not indexed then
        indexed = index_entries(job, uv.hrtime() + SLICE_NS)
        return nil
      end
      return write_index(job)
    end)
    if not ok then
      return done(false, tostring(a))
    end
    if a == nil then
      -- A timer, not `vim.schedule`: keys and redraws get their turn in between.
      return vim.defer_fn(step, 1)
    end
    done(a, b)
  end
  step()
end

---Delete cache file for current CWD.
---@param dir string
---@param ns  string
---@param variant string|nil  see `cache_path`
---@param opts { keep_pending?: boolean }|nil  let a `save_async` under way still write (a rebuild that may join the
---build it belongs to)
---@return boolean, string|nil
function M.clear(dir, ns, variant, opts)
  local path = cache_path(dir, ns, variant)
  if not (opts and opts.keep_pending) then
    supersede(path)
  end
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
