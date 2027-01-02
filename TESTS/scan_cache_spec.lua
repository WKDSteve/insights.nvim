-- TESTS/scan_cache_spec.lua — the on-disk symbol cache.
--
-- Everything here is real file I/O into a fixture directory: the cache is a
-- JSON file, and the questions worth asking of it are about invalidation --
-- version, working directory, age, and whether the indexed files have been
-- touched since. A stubbed filesystem would answer none of them.

return function(H)
  local cache = require("insights.scan.cache")

  local dir, cleanup = H.fixture("scan-cache")
  local cache_dir = dir .. "/cachedir"
  local src = dir .. "/src.lua"
  vim.fn.writefile({ "local function f() end" }, src)

  ---@param filename string
  ---@param name string
  ---@return table
  local function entry(filename, name)
    return { filename = filename, name = name, lnum = 1, col = 1, language = "lua" }
  end

  -- Cold --------------------------------------------------------------------
  local cold, cold_reason = cache.load(cache_dir, "symbols", 0)
  H.eq(cold, nil, "a cache that was never written loads nothing")
  H.ok(type(cold_reason) == "string", "with a reason")
  H.eq(cache.stats(cache_dir, "symbols"), nil, "and has no stats")

  -- Save and load back ------------------------------------------------------
  local ok_save, save_err = cache.save(cache_dir, "symbols", { entry(src, "f") })
  H.ok(ok_save, "saving creates the cache file")
  H.eq(save_err, nil, "with no error")

  local warm, warm_reason = cache.load(cache_dir, "symbols", 0)
  H.ok(warm, "and it loads back")
  H.eq(warm_reason, nil, "with no miss reason")
  H.eq(#warm, 1, "holding the entries it was given")
  H.eq(warm[1].name, "f", "unwrapped from the index record they were stored in")
  H.eq(warm[1].filename, src, "with their own fields intact")

  -- stats --------------------------------------------------------------------
  local stats = cache.stats(cache_dir, "symbols")
  H.ok(stats, "stats answers once there is a cache")
  H.eq(stats.entry_count, 1, "counting the stored entries")
  H.eq(stats.cwd, vim.fn.getcwd(), "recording the directory it was built for")
  H.ok(type(stats.indexed_at) == "number", "and when")
  H.ok(stats.size_bytes > 0, "with the file's size")
  H.contains(stats.path, "symbols_", "and its path, namespaced")

  -- The path is keyed by the *current* working directory, so two projects
  -- never share a cache file.
  H.contains(stats.path, cache_dir, "inside the configured cache directory")
  H.contains(stats.path, ".json", "as JSON")

  -- TTL ----------------------------------------------------------------------
  H.ok(cache.load(cache_dir, "symbols", 3600), "a fresh cache is inside a one-hour TTL")
  -- A TTL of zero (or less) disables the age check entirely rather than
  -- expiring everything immediately.
  H.ok(cache.load(cache_dir, "symbols", 0), "a TTL of 0 means no age check")
  -- A wrong-type TTL (e.g. a string surviving config.setup(), which never
  -- validates this scalar) must degrade to "no age check" too, rather than
  -- crash the `> 0` comparison (ERR-22).
  H.ok(cache.load(cache_dir, "symbols", "3600"), "a wrong-type TTL does not crash the loader")

  -- Rewrite the stored `indexed_at` into the past and the age check bites.
  local json = require("lib.nvim.fs.json")
  local blob = json.read(stats.path)
  blob.indexed_at = os.time() - 10000
  json.write(stats.path, blob)
  local expired, expired_reason = cache.load(cache_dir, "symbols", 60)
  H.eq(expired, nil, "a cache older than the TTL is a miss")
  H.contains(expired_reason or "", "expired", "and says so")

  -- A header field of the wrong type: a miss, not an error.
  for _, bad in ipairs({ vim.NIL, "yesterday", {} }) do
    blob = json.read(stats.path)
    blob.indexed_at = bad
    vim.fn.writefile({ vim.json.encode(blob) }, stats.path)
    local ok_bad, bad_hit = pcall(cache.load, cache_dir, "symbols", 60)
    H.ok(ok_bad, "indexed_at = " .. vim.inspect(bad) .. " does not raise: " .. tostring(bad_hit))
    H.eq(bad_hit, nil, "it is no cache")
    blob.entries = vim.NIL
    vim.fn.writefile({ vim.json.encode(blob) }, stats.path)
    local ok_stats, bad_stats = pcall(cache.stats, cache_dir, "symbols")
    H.ok(ok_stats, "nor do the stats: " .. tostring(bad_stats))
    H.eq(bad_stats, nil, "which have nothing to report")
    blob.entries = {}
  end
  cache.save(cache_dir, "symbols", { entry(src, "f") })

  -- Version ------------------------------------------------------------------
  blob = json.read(stats.path)
  blob.indexed_at = os.time()
  blob.version = "0.0.1-from-an-older-insights"
  json.write(stats.path, blob)
  local stale_version, version_reason = cache.load(cache_dir, "symbols", 0)
  H.eq(stale_version, nil, "a cache written by another version is a miss")
  H.eq(version_reason, "version mismatch", "named exactly")

  -- Working directory --------------------------------------------------------
  blob = json.read(stats.path)
  blob.version = "1.0.0"
  blob.cwd = "/somewhere/else/entirely"
  json.write(stats.path, blob)
  local other_cwd, cwd_reason = cache.load(cache_dir, "symbols", 0)
  H.eq(other_cwd, nil, "a cache built for another directory is a miss")
  H.eq(cwd_reason, "different CWD", "named exactly")

  -- Source mtime -------------------------------------------------------------
  -- The point of the whole file: an index whose sources changed is wrong, and
  -- silently serving it is worse than rebuilding.
  cache.save(cache_dir, "symbols", { entry(src, "f") })
  H.ok(cache.load(cache_dir, "symbols", 0), "a cache matching its sources loads")

  blob = json.read(stats.path)
  blob.entries[1].file_mtime = 1
  json.write(stats.path, blob)
  local touched, touched_reason = cache.load(cache_dir, "symbols", 0)
  H.eq(touched, nil, "a source newer than the record is a miss")
  H.eq(touched_reason, "source files changed", "named exactly")

  -- A recorded file that no longer exists is the same kind of miss: the
  -- index describes a tree that is gone.
  cache.save(cache_dir, "symbols", { entry(dir .. "/deleted.lua", "gone") })
  local vanished, vanished_reason = cache.load(cache_dir, "symbols", 0)
  H.eq(vanished, nil, "a recorded file that is not there is a miss")
  H.eq(vanished_reason, "source files changed", "under the same reason")

  -- Namespaces are separate --------------------------------------------------
  cache.save(cache_dir, "symbols", { entry(src, "f") })
  cache.save(cache_dir, "other", { entry(src, "g"), entry(src, "h") })
  H.eq(#cache.load(cache_dir, "symbols", 0), 1, "one namespace keeps its own entries")
  H.eq(#cache.load(cache_dir, "other", 0), 2, "and the other keeps its own")
  H.ok(
    cache.stats(cache_dir, "symbols").path ~= cache.stats(cache_dir, "other").path,
    "in separate files"
  )

  -- clear --------------------------------------------------------------------
  local ok_clear, clear_err = cache.clear(cache_dir, "symbols")
  H.ok(ok_clear, "clearing removes the file")
  H.eq(clear_err, nil, "without an error")
  H.eq(cache.load(cache_dir, "symbols", 0), nil, "and the cache is cold again")
  H.ok(cache.load(cache_dir, "other", 0), "while the other namespace survives")

  -- Clearing again is a no-op, not a failure: a cache that is not there is already cleared.
  local ok_again, again_err = cache.clear(cache_dir, "symbols")
  H.ok(ok_again, "clearing an already-cleared cache still answers ok")
  H.eq(again_err, nil, "with no error")

  -- A file that stays is not reported as cleared. A folder under the cache's name is one no unlink removes.
  cache.save(cache_dir, "stuck", { entry(src, "f") })
  local stuck = cache.stats(cache_dir, "stuck").path
  os.remove(stuck)
  vim.fn.mkdir(stuck, "p")
  local ok_stuck, stuck_err = cache.clear(cache_dir, "stuck")
  H.eq(ok_stuck, false, "what could not be removed is a failure")
  H.ok(type(stuck_err) == "string" and stuck_err ~= "", "with the reason")
  H.eq(vim.fn.isdirectory(stuck), 1, "it is still there")
  vim.fn.delete(stuck, "d")

  -- A record whose entry names no file cannot be verified against the tree.
  -- `save` requires a `.filename` per its own contract, so this can only come
  -- from a hand-edited or older cache file -- and it is treated as a miss
  -- rather than trusted. Caught by the SEC-33 shape validation now, before
  -- the mtime check even runs -- a more specific reason than the generic
  -- "source files changed" this used to fall through to.
  cache.save(cache_dir, "nameless", { entry(src, "f") })
  local nameless_path = cache.stats(cache_dir, "nameless").path
  local nameless_blob = json.read(nameless_path)
  nameless_blob.entries[1].entry.filename = nil
  json.write(nameless_path, nameless_blob)
  local nameless, nameless_reason = cache.load(cache_dir, "nameless", 0)
  H.eq(nameless, nil, "an entry naming no file cannot be verified")
  H.contains(nameless_reason or "", "corrupt cache", "so the whole cache is rejected")

  -- A persisted cache is untrusted input (SEC-33): decoding as valid JSON is
  -- not the same as matching what this module actually wrote. filename in
  -- particular reaches uv.fs_stat below the validation, which raises
  -- (rather than erroring cleanly) on anything but a string -- a shape a
  -- hand-edited or hostile cache file can produce even though save() never
  -- writes one.
  do
    -- A JSON `null` decodes to a still-truthy, still-not-a-string sentinel,
    -- not Lua `nil` -- write it as real JSON text rather than assigning Lua
    -- nil (which would just drop the key and hit the "nameless" case above).
    cache.save(cache_dir, "null-filename", { entry(src, "f") })
    local null_path = cache.stats(cache_dir, "null-filename").path
    local raw = table.concat(vim.fn.readfile(null_path), "\n")
    raw = raw:gsub('"filename":%s*"[^"]*"', '"filename":null', 1)
    vim.fn.writefile({ raw }, null_path)
    local null_fn, null_reason = cache.load(cache_dir, "null-filename", 0)
    H.eq(null_fn, nil, "a JSON null filename does not crash the loader")
    H.contains(null_reason or "", "corrupt cache", "and is rejected, not trusted")
  end

  do
    -- entries itself can be any JSON value, not just the list save() writes.
    cache.save(cache_dir, "scalar-entries", { entry(src, "f") })
    local scalar_path = cache.stats(cache_dir, "scalar-entries").path
    local scalar_blob = json.read(scalar_path)
    scalar_blob.entries = "not a list"
    json.write(scalar_path, scalar_blob)
    local scalar, scalar_reason = cache.load(cache_dir, "scalar-entries", 0)
    H.eq(scalar, nil, "a non-list entries value does not crash the loader")
    H.contains(scalar_reason or "", "corrupt cache", "and is rejected")
  end

  do
    -- lnum/col reach nvim_win_set_cursor downstream; a non-number there must
    -- be caught here too, not just filename.
    cache.save(cache_dir, "bad-lnum", { entry(src, "f") })
    local lnum_path = cache.stats(cache_dir, "bad-lnum").path
    local lnum_blob = json.read(lnum_path)
    lnum_blob.entries[1].entry.lnum = "not a number"
    json.write(lnum_path, lnum_blob)
    local bad_lnum, bad_lnum_reason = cache.load(cache_dir, "bad-lnum", 0)
    H.eq(bad_lnum, nil, "a non-number lnum does not crash the loader")
    H.contains(bad_lnum_reason or "", "corrupt cache", "and is rejected")
  end

  do
    -- No cap on entry count meant a corrupt/hostile cache could balloon into
    -- an unbounded number of fs_stat calls on every load.
    local many = {}
    for i = 1, 5 do
      many[i] = entry(src, "f" .. i)
    end
    cache.save(cache_dir, "capped", many)
    local capped_path = cache.stats(cache_dir, "capped").path
    local capped_blob = json.read(capped_path)
    local template = capped_blob.entries[1]
    local real_max = cache.MAX_ENTRIES
    cache.MAX_ENTRIES = 50
    local huge = {}
    for i = 1, 51 do
      huge[i] = vim.deepcopy(template)
    end
    capped_blob.entries = huge
    json.write(capped_path, capped_blob)
    local over_cap, over_cap_reason = cache.load(cache_dir, "capped", 0)

    -- What `load` would refuse is not written, and the smaller index before it does not stay in its place.
    cache.save(cache_dir, "capped", many)
    local too_many = {}
    for i = 1, 51 do
      too_many[i] = entry(src, "f" .. i)
    end
    local ok_over, err_over = cache.save(cache_dir, "capped", too_many)
    local left = cache.stats(cache_dir, "capped")
    cache.MAX_ENTRIES = real_max
    H.eq(over_cap, nil, "an entry count over the cap is rejected")
    H.contains(over_cap_reason or "", "corrupt cache", "not silently truncated")
    H.eq(ok_over, false, "saving more than the cap is refused")
    H.contains(err_over or "", "51 entries", "saying why")
    H.eq(left, nil, "and leaves no older index behind")

    -- A large project: every index that is written can be read again.
    local large = {}
    for i = 1, 20001 do
      large[i] = entry(src, "f" .. i)
    end
    H.ok(cache.save(cache_dir, "large", large), "20001 symbols are saved")
    local back, back_reason = cache.load(cache_dir, "large", 0)
    H.ok(back, "and loaded: " .. tostring(back_reason))
    H.eq(#back, 20001, "all of them")
  end

  -- stats distinguishes "no cache" from "cache present but unreadable"
  -- (ERR-11): both used to answer plain `nil`, so :checkhealth and
  -- `:Insights cache info` told the user to build a cache they already had.
  local no_stats, no_stats_reason = cache.stats(cache_dir, "corrupt-ns")
  H.eq(no_stats, nil, "no file at all -> no stats")
  H.eq(no_stats_reason, "no cache file", "named exactly")

  cache.save(cache_dir, "corrupt-ns", { entry(src, "f") })
  local corrupt_path = cache.stats(cache_dir, "corrupt-ns").path
  vim.fn.writefile({ "{ not valid json" }, corrupt_path)
  local corrupt_stats, corrupt_reason = cache.stats(cache_dir, "corrupt-ns")
  H.eq(corrupt_stats, nil, "an unparseable cache file still has no stats")
  H.ok(
    type(corrupt_reason) == "string" and corrupt_reason ~= "no cache file",
    "but the reason says it exists and is broken, not that it is missing"
  )

  -- save_async --------------------------------------------------------------
  -- The same file as `save`, written over several turns of the event loop, whole or not at all.
  do
    local many = {}
    for i = 1, 20000 do
      many[i] = entry(i % 2 == 0 and src or (dir .. "/gone" .. (i % 7) .. ".lua"), "f" .. i)
    end
    local function path_of(ns)
      cache.save(cache_dir, ns, { entry(src, "probe") })
      local path = cache.stats(cache_dir, ns).path
      cache.clear(cache_dir, ns)
      return path
    end
    local function decoded(path)
      local t = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
      t.indexed_at = nil
      for _, ie in ipairs(t.entries) do
        ie.indexed_at = nil
        -- "now" for a file that is not there
        if ie.entry.filename ~= src then
          ie.file_mtime = nil
        end
      end
      return t
    end

    local turns, answer = 0, nil
    local path = path_of("async")
    cache.save_async(cache_dir, "async", many, nil, nil, function(ok, err)
      answer = { ok = ok, err = err }
    end)
    H.eq(answer, nil, "a large index is not written within the call")
    H.eq(vim.uv.fs_stat(path), nil, "and there is no half of it")
    local timer = assert(vim.uv.new_timer())
    timer:start(1, 1, function()
      turns = turns + 1
    end)
    H.ok(
      vim.wait(30000, function()
        return answer ~= nil
      end, 1),
      "it answers"
    )
    timer:stop()
    timer:close()
    H.eq(answer.ok, true, tostring(answer.err))
    H.ok(turns > 0, "the event loop ran in between")
    H.eq(#vim.fn.glob(cache_dir .. "/*.tmp", true, true), 0, "no temp file is left")
    local async = decoded(path)
    H.ok(cache.save(cache_dir, "async", many), "the same index, saved at once")
    H.ok(vim.deep_equal(async, decoded(path)), "holds the same")

    -- a clear while the save is under way: nothing comes back
    answer = nil
    cache.clear(cache_dir, "async")
    cache.save_async(cache_dir, "async", many, nil, nil, function(ok)
      answer = { ok = ok }
    end)
    cache.clear(cache_dir, "async")
    vim.wait(30000, function()
      return answer ~= nil
    end, 1)
    H.eq(vim.uv.fs_stat(path), nil, "a cleared cache stays cleared")

    -- a rebuild clears and keeps what is under way
    answer = nil
    cache.save_async(cache_dir, "async", many, nil, nil, function(ok)
      answer = { ok = ok }
    end)
    cache.clear(cache_dir, "async", nil, { keep_pending = true })
    vim.wait(30000, function()
      return answer ~= nil
    end, 1)
    H.ok(vim.uv.fs_stat(path), "the pending save still writes")

    -- a later save wins over the one under way
    answer = nil
    cache.save_async(cache_dir, "async", many, nil, nil, function(ok)
      answer = { ok = ok }
    end)
    cache.save(cache_dir, "async", { entry(src, "newer") })
    vim.wait(30000, function()
      return answer ~= nil
    end, 1)
    H.eq(cache.stats(cache_dir, "async").entry_count, 1, "the newer index stays")

    -- what cannot be written answers, and leaves the old file
    answer = nil
    cache.save_async(
      cache_dir,
      "async",
      { { filename = src, bad = function() end } },
      nil,
      nil,
      function(ok, err)
        answer = { ok = ok, err = err }
      end
    )
    vim.wait(30000, function()
      return answer ~= nil
    end, 1)
    H.eq(answer.ok, false, "an entry that cannot be encoded fails the save")
    H.contains(answer.err, "encode failed", "and says so")
    H.eq(cache.stats(cache_dir, "async").entry_count, 1, "the file stays as it was")
  end

  cleanup()
end
