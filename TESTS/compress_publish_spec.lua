-- TESTS/compress_publish_spec.lua -- the finished archive in the place of one that is a link or has a second name: a
-- full disk leaves the older archive as it was.
--
-- The archiver and the full disk are stand-ins; the files are real.

return function(H)
  local uv = vim.uv
  local replaced = { "insights.util.platform", "insights.compress" }
  local saved = {}
  for _, name in ipairs(replaced) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  local function put(path, text)
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  local function read(path)
    local fd = io.open(path, "rb")
    if not fd then
      return "(gone)"
    end
    local text = fd:read("*a")
    fd:close()
    return text
  end

  local new = ""
  package.loaded["insights.util.platform"] = {
    is_windows = function()
      return false
    end,
    run_shell = function(cmd, cb)
      local out = cmd:match(" %-czf (.-) %-C ")
      if out then
        put((out:gsub("^['\"]", ""):gsub("['\"]$", "")), new)
      end
      cb(true, "", "")
    end,
  }
  local compress = require("insights.compress")
  local dir, cleanup = H.fixture("compress-publish")
  local out_dir = dir .. "/app/compressed"
  vim.fn.mkdir(out_dir, "p")
  local archive = out_dir .. "/app.tar.gz"

  ---@param text string
  ---@return boolean|nil ok
  ---@return string|nil msg
  local function pack(text)
    new = text
    local ok, msg
    compress.compress(dir .. "/app", { engine = "tar", outdir = "" }, function(o, m)
      ok, msg = o, m
    end)
    return ok, msg
  end

  local real = { write = uv.fs_write, copy = uv.fs_copyfile, rename = uv.fs_rename }
  ---@param limit integer  how large a file may get
  local function full_disk(limit)
    ---@diagnostic disable-next-line: duplicate-set-field
    uv.fs_write = function(fd, data, offset)
      if offset >= limit then
        return nil, "ENOSPC: no space left on device", "ENOSPC"
      end
      return real.write(fd, data:sub(1, limit - offset), offset)
    end
    -- What libuv does (measured under a file size limit): a copy that fails deletes its target.
    ---@diagnostic disable-next-line: duplicate-set-field
    uv.fs_copyfile = function(_, to)
      uv.fs_unlink(to)
      return nil, "ENOSPC: no space left on device", "ENOSPC"
    end
  end
  local function restore()
    uv.fs_write, uv.fs_copyfile, uv.fs_rename = real.write, real.copy, real.rename
  end

  local ok_body, err_body = pcall(function()
    put(archive, "old archive")
    H.ok(uv.fs_link(archive, dir .. "/second.tar.gz"), "the archive has a second name")
    full_disk(15)
    local ok, msg = pack("a new and longer archive")
    restore()
    H.eq(ok, false, "a full disk is a failure")
    H.contains(tostring(msg), "ENOSPC", "with its reason")
    H.eq(read(archive), "old archive", "the older archive is as it was")
    H.eq(read(dir .. "/second.tar.gz"), "old archive", "under its second name, too")
    H.eq(#vim.fn.readdir(out_dir), 1, "nothing unfinished is left")

    H.eq(pack("a new and longer archive"), true, "with space it is replaced")
    H.eq(read(dir .. "/second.tar.gz"), "a new and longer archive", "under both names")
    H.eq(pack("short"), true, "by a shorter one, too")
    H.eq(read(archive), "short", "of which nothing longer is left behind")

    -- Windows, while a program has the archive open.
    uv.fs_unlink(dir .. "/second.tar.gz")
    ---@diagnostic disable-next-line: duplicate-set-field
    uv.fs_rename = function()
      return nil, "EPERM: operation not permitted", "EPERM"
    end
    full_disk(8)
    ok = pack("a longer archive")
    H.eq(ok, false, "a refused rename and a full disk")
    H.eq(read(archive), "short", "leave the older archive")
    restore()

    uv.fs_unlink(archive)
    put(dir .. "/elsewhere.tar.gz", "old")
    if uv.fs_symlink(dir .. "/elsewhere.tar.gz", archive) then
      H.eq(pack("new"), true, "an archive that is a link is replaced")
      H.eq(read(dir .. "/elsewhere.tar.gz"), "new", "where the link points to")
      H.eq(uv.fs_lstat(archive).type, "link", "and the link stays")
    end
  end)

  restore()
  for _, name in ipairs(replaced) do
    package.loaded[name] = saved[name]
  end
  cleanup()
  H.ok(ok_body, tostring(err_body))
end
