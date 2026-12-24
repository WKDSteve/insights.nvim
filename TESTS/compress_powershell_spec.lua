-- TESTS/compress_powershell_spec.lua -- what the archive of the PowerShell engine holds: no `.git`, visible or not, at
-- any depth; not the archive or the listing itself; no hidden files; and a run that fails keeps the older archive.
--
-- Needs Windows and a real powershell: which entries end up in the archive shows only there. The platform layer is a
-- stand-in that runs each command and waits for it.

return function(H)
  if vim.fn.has("win32") ~= 1 or vim.fn.executable("powershell") ~= 1 then
    print("n/a  the PowerShell engine is Windows-only and needs powershell.exe")
    return
  end

  local replaced = { "insights.util.platform", "insights.compress" }
  local saved = {}
  for _, name in ipairs(replaced) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  ---@param cmd string
  local function powershell(cmd)
    return vim
      .system(
        { "powershell", "-NoProfile", "-NonInteractive", "-Command", cmd },
        { text = true, stdin = false }
      )
      :wait(30000)
  end

  local first = "" -- put in front of the archive command
  package.loaded["insights.util.platform"] = {
    is_windows = function()
      return true
    end,
    run_shell = function(cmd, cb)
      local res = powershell((cmd:find("ZipFile", 1, true) and first or "") .. cmd)
      cb(res.code == 0, res.stdout or "", res.stderr or "")
    end,
  }
  local compress = require("insights.compress")
  local quote = require("lib.nvim.cross.powershell").escape_single

  local dir, cleanup = H.fixture("compress-powershell")
  -- Brackets and a quote: neither a wildcard nor the end of a string.
  local name = "app [1] it's"
  local app = dir .. "/" .. name
  local archive = app .. "/compressed/" .. name .. ".zip"
  local links = { app .. "/up", app .. "/dep", app .. "/linked/dep" }

  local function put(rel)
    vim.fn.mkdir(vim.fs.dirname(app .. "/" .. rel), "p")
    vim.fn.writefile({ "x" }, app .. "/" .. rel)
  end

  ---@return boolean|nil ok
  ---@return string|nil msg
  local function pack()
    local ok, msg
    compress.compress(app, { engine = "powershell", outdir = "" }, function(o, m)
      ok, msg = o, m
    end)
    return ok, msg
  end

  ---The entries of the archive, without the folder's name in front.
  ---@return table<string, true>
  local function members()
    local res = powershell(
      "Add-Type -AssemblyName System.IO.Compression.FileSystem; "
        .. "$zip = [IO.Compression.ZipFile]::OpenRead('"
        .. quote(archive)
        .. "'); try { $zip.Entries | ForEach-Object { $_.FullName } } finally { $zip.Dispose() }"
    )
    H.eq(res.code, 0, "the archive can be read: " .. tostring(res.stderr))
    local out = {}
    for line in (res.stdout or ""):gmatch("[^\r\n]+") do
      local entry = line:gsub("\\", "/")
      H.eq(entry:sub(1, #name + 1), name .. "/", "every entry lies below the folder: " .. entry)
      out[entry:sub(#name + 2)] = true
    end
    return out
  end

  local ok_body, err_body = pcall(function()
    for _, rel in ipairs({
      "a.txt",
      "sub/b.txt",
      ".git/config",
      "sub/.git/config",
      "link/.git",
      "link/c.txt",
      "bare/.git/config",
      "x.git/keep",
      "hidden.txt",
      "compressed/mine.txt",
    }) do
      put(rel)
    end
    vim.fn.mkdir(app .. "/empty", "p")
    vim.fn.mkdir(app .. "/linked", "p")
    -- Junctions: one up to the project itself (following it never ends), two out to a folder beside it.
    vim.fn.mkdir(dir .. "/store", "p")
    vim.fn.writefile({ "x" }, dir .. "/store/dep.txt")
    for link, target in pairs({
      [links[1]] = app,
      [links[2]] = dir .. "/store",
      [links[3]] = dir .. "/store",
    }) do
      local made, err = vim.uv.fs_symlink(target, link, { dir = true, junction = true })
      H.ok(made, "a junction: " .. tostring(err))
    end
    local hide = powershell(
      "(Get-Item -LiteralPath '" .. quote(app .. "/hidden.txt") .. "').Attributes += 'Hidden'"
    )
    H.eq(hide.code, 0, "a hidden file: " .. tostring(hide.stderr))

    -- Twice: the second run finds the archive and the listing of the first.
    for run = 1, 2 do
      local ok, msg = pack()
      H.eq(ok, true, "run " .. run .. " succeeds: " .. tostring(msg))
      local got = members()
      for _, rel in ipairs({
        "a.txt",
        "sub/b.txt",
        "link/c.txt",
        "x.git/keep",
        "compressed/mine.txt",
        "empty/",
        -- nothing in them is packed, the folders are
        "bare/",
        "linked/",
      }) do
        H.ok(
          got[rel],
          "run " .. run .. ": " .. rel .. " is packed, got " .. vim.inspect(vim.tbl_keys(got))
        )
      end
      for entry in pairs(got) do
        H.falsy(
          ("/" .. entry .. "/"):lower():find("/.git/", 1, true),
          "run " .. run .. ": no .git, but " .. entry
        )
        H.falsy(entry == "hidden.txt", "run " .. run .. ": a hidden file stays out")
        H.falsy(
          entry:find("^up/") or entry:find("dep", 1, true),
          "run " .. run .. ": a junction is not entered, but " .. entry
        )
        H.falsy(
          entry:find(".zip", 1, true),
          "run " .. run .. ": the archive does not hold itself: " .. entry
        )
        H.falsy(entry:find("file-list", 1, true), "run " .. run .. ": nor the listing")
      end
      local listing = H.read(app .. "/compressed/file-list.txt"):gsub("\\", "/")
      H.contains(listing, "/x.git/keep", "run " .. run .. ": the listing names what is packed")
      H.excludes(listing, "/.git", "run " .. run .. ": and no .git")
    end

    -- A file that another handle holds closed to everyone: the run fails in the middle.
    local before = vim.uv.fs_stat(archive).size
    put("new.txt")
    first = "$hold = [IO.File]::Open('"
      .. quote(app .. "/sub/b.txt")
      .. "', 'Open', 'Read', 'None'); "
    local ok, msg = pack()
    H.eq(ok, false, "the run fails: " .. tostring(msg))
    H.eq(vim.uv.fs_stat(archive).size, before, "and the older archive is as it was")
    H.eq(#vim.fn.readdir(app .. "/compressed"), 3, "nothing half-written is left")
  end)

  for _, mod in ipairs(replaced) do
    package.loaded[mod] = saved[mod]
  end
  -- The junctions go first, each on its own: the fixture is only removed when no link is left to delete through.
  local unlinked = true
  for _, link in ipairs(links) do
    vim.uv.fs_rmdir(link)
    unlinked = unlinked and vim.uv.fs_lstat(link) == nil
  end
  if unlinked then
    cleanup()
  end
  H.ok(ok_body, tostring(err_body))
  H.ok(unlinked, "the junctions are removed")
end
