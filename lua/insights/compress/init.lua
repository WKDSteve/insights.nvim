---@module 'insights.compress'
---@brief Async project compression for :Insights compress.
---
--- Supported engines:
---   "tar"        — find + tar  → .tar.gz   (Unix/macOS)
---   "zip"        — find + zip  → .zip      (Unix/macOS, requires zip)
---   "powershell" — Get-ChildItem + .NET ZipFile → .zip (Windows)
---   "auto"       — tar on Unix, powershell on Windows (default)
---
--- outdir resolution (compress.outdir in config):
---   ""  (default) → <path>/compressed/    (inside the project directory)
---   non-empty     → <outdir>/<name>-compressed/

local platform = require("insights.util.platform")
local notify = require("insights.util.notify").create("[insights.compress]")
local expand_path = require("lib.nvim.cross.fs.expand_path")
local ps_escape = require("lib.nvim.cross.powershell").escape_single

local uv = vim.uv or vim.loop

local M = {}

---@internal
---An existing folder by its long name on Windows. PowerShell lists the content of an 8.3 name (`LONGFO~1`) under the
---long one: the files this module writes were not recognized there, and the archive was packed into itself.
---@param dir string
---@return string
local function long_name(dir)
  if not platform.is_windows() or not dir:find("~%d") then
    return dir
  end
  return uv.fs_realpath(dir) or dir
end

-- ---------------------------------------------------------------------------
-- Outdir resolution
-- ---------------------------------------------------------------------------

---@internal
---Resolve and create the output directory.
---@param path       string  Absolute directory being compressed.
---@param cfg_outdir string  compress.outdir from config ("" = <path>/compressed, inside the project).
---@return string|nil outdir
---@return string|nil errmsg
local function resolve_outdir(path, cfg_outdir)
  -- Always "/", never `platform.is_windows()`-conditional: this path goes
  -- straight into `vim.fn.mkdir` below, real Lua-side I/O that Neovim
  -- resolves identically on every host regardless of which shell an engine
  -- later runs. A backslash here used to survive unmangled on Linux, where
  -- it is just an ordinary filename character, not a directory boundary --
  -- `mkdir -p` created one oddly-named entry instead of nested directories.
  local sep = "/"
  local outdir
  if not cfg_outdir or cfg_outdir == "" then
    outdir = path .. sep .. "compressed"
  else
    local name = vim.fn.fnamemodify(path, ":t")
    -- config/init.lua already ran this through expand_path at merge time;
    -- a `:Insights compress` outdir override bypasses that, so this is the
    -- only expansion it sees. Either way, no `vim.fn.expand()`: a backtick
    -- span or a leading `%`/`#` must not be read as shell/Vim-specials.
    -- A folder that is there under this very name is taken as written.
    local exists = cfg_outdir:sub(1, 1) ~= "~" and vim.fn.isdirectory(cfg_outdir) == 1
    outdir = (exists and cfg_outdir or expand_path(cfg_outdir)) .. sep .. name .. "-compressed"
  end
  local ok = pcall(vim.fn.mkdir, outdir, "p")
  if not ok then
    return nil, "could not create output directory: " .. outdir
  end
  return long_name(outdir), nil
end

-- ---------------------------------------------------------------------------
-- Engine implementations
-- ---------------------------------------------------------------------------

local engines = {}

---@internal
---Where the archiver writes until it is through: next to the archive, so the rename stays on one file system, and
---unique per Neovim.
---@param out_path string
---@return string
local function part_path(out_path)
  return ("%s.%d.part"):format(out_path, uv.os_getpid())
end

local CHUNK = 1024 * 1024

---@internal
---Copy the bytes `from`..`to` (exclusive) of one open file to the same place of another.
---@param src integer
---@param dst integer
---@param from integer
---@param to integer
---@return string|nil err
local function copy_range(src, dst, from, to)
  while from < to do
    local bytes, read_err = uv.fs_read(src, math.min(CHUNK, to - from), from)
    if not bytes or bytes == "" then
      return read_err or "the finished archive is cut short"
    end
    local n, err = uv.fs_write(dst, bytes, from)
    if not n or n == 0 then
      return err or "nothing written"
    end
    from = from + n
  end
end

---@internal
---Write the content of `part` into the existing file `out_path`. Not `fs_copyfile`: it deletes its target when it
---fails. What goes beyond the old size is written first, since only that needs new space: on a full disk the file is
---cut back and has its old content.
---@param part string
---@param out_path string
---@return string|nil err
local function write_into(part, out_path)
  local src, src_err = uv.fs_open(part, "r", 0)
  if not src then
    return src_err
  end
  local dst, dst_err = uv.fs_open(out_path, "r+", 0)
  if not dst then
    uv.fs_close(src)
    return dst_err
  end
  local size, old = uv.fs_fstat(src).size, uv.fs_fstat(dst).size
  local err = copy_range(src, dst, old, size)
  if err then
    uv.fs_ftruncate(dst, old)
  else
    err = copy_range(src, dst, 0, math.min(old, size))
    if not err then
      local ok, cut_err = uv.fs_ftruncate(dst, size)
      err = not ok and cut_err or nil
    end
  end
  uv.fs_close(src)
  local closed, close_err = uv.fs_close(dst)
  return err or (not closed and close_err or nil)
end

---@internal
---Put the finished `part` in the place of `out_path`. A rename, except where it would do more than change the
---content: for a link it is the file behind it that is replaced, a file with several hard links is written into, a
---write-protected one is left alone.
---@param part string
---@param out_path string
---@return string|nil err
local function publish(part, out_path)
  out_path = uv.fs_realpath(out_path) or out_path
  local st = uv.fs_lstat(out_path)
  if st and not uv.fs_access(out_path, "W") then
    uv.fs_unlink(part)
    return "cannot write " .. out_path
  end
  local err
  if not (st and st.nlink > 1) then
    local ok, rename_err = uv.fs_rename(part, out_path)
    if ok then
      return nil
    end
    err = rename_err
  end
  -- Also the way out when the rename is refused (Windows, while a program holds the archive open; a link to another
  -- file system).
  if st then
    err = write_into(part, out_path)
  end
  uv.fs_unlink(part)
  return err
end

---@internal
---The end of an archiver run: the result goes to `on_complete`, the archive to its place only when it is whole.
---@param label string       the archiver, for the message
---@param part string
---@param out_path string
---@param on_complete fun(success: boolean, message: string)
---@return fun(ok: boolean, stdout: string, stderr: string)
local function archived(label, part, out_path, on_complete)
  return function(ok, _, err)
    if not ok then
      uv.fs_unlink(part)
      on_complete(false, label .. " failed: " .. err)
      return
    end
    local publish_err = publish(part, out_path)
    if publish_err then
      on_complete(false, label .. " failed: " .. publish_err)
    else
      on_complete(true, "compressed → " .. out_path)
    end
  end
end

---@internal
---The name the archiver packs, relative to the parent directory: `-x` would be read as options, `./-x` is a path.
---@param name string
---@return string
local function member(name)
  return name:sub(1, 1) == "-" and "./" .. name or name
end

---@internal
---The exclude patterns for the files this module itself writes, quoted for the shell: with the default `outdir`
---they lie inside the directory being packed, and tar would put its own half-written output into the archive. Only
---these files, not the folder: `compressed/` may be the project's own. The `.part` of every run counts, not only of
---this one: another Neovim may be packing the same project.
---@param path string
---@param out_path string the archive
---@param list_path string
---@return string[]
local function own_files(path, out_path, list_path)
  local out = {}
  for _, own in ipairs({ { out_path, "" }, { out_path, ".*.part" }, { list_path, "" } }) do
    local file, pattern = own[1], own[2]
    if file:sub(1, #path + 1) == path .. "/" then
      local name = member(vim.fn.fnamemodify(path, ":t")) .. file:sub(#path + 1)
      -- The archivers read a pattern: `[x]` in a directory name has to stand for itself.
      out[#out + 1] = vim.fn.shellescape(name:gsub("[%*%?%[%]\\]", "\\%0") .. pattern)
    end
  end
  return out
end

---@internal
---Compress `path` into `outdir` via find + tar (Unix/macOS).
---@param path string
---@param outdir string
---@param on_complete fun(success: boolean, message: string)
function engines.tar(path, outdir, on_complete)
  local name = vim.fn.fnamemodify(path, ":t")
  local out_path = outdir .. "/" .. name .. ".tar.gz"
  local part = part_path(out_path)
  local list_path = outdir .. "/file-list.txt"
  local parent = vim.fn.shellescape(vim.fn.fnamemodify(path, ":h"))

  local cmd_list = "find "
    .. vim.fn.shellescape(path)
    .. " -name .git -prune -o -print > "
    .. vim.fn.shellescape(list_path)
  -- A bare name: tar matches the pattern against the member names (`<name>/.git/...`), so the absolute path that
  -- stood here never matched and the whole repository history went into the archive.
  local cmd_arc = "tar --exclude=" .. vim.fn.shellescape(".git")
  for _, pattern in ipairs(own_files(path, out_path, list_path)) do
    cmd_arc = cmd_arc .. " --exclude=" .. pattern
  end
  cmd_arc = cmd_arc
    .. " -czf "
    .. vim.fn.shellescape(part)
    .. " -C "
    .. parent
    .. " "
    .. vim.fn.shellescape(member(name))

  platform.run_shell(cmd_list, function(ok1, _, err1)
    if not ok1 then
      on_complete(false, "file listing failed: " .. err1)
      return
    end
    -- The file is there before tar starts: tar has it made by a child process while it already reads the project, and a
    -- folder that gets a new entry in that moment ends the run with "file changed as we read it".
    local fd, open_err = uv.fs_open(part, "w", 438) -- 0666, less the umask, as tar makes it
    if not fd then
      on_complete(false, "tar failed: " .. open_err)
      return
    end
    uv.fs_close(fd)
    platform.run_shell(cmd_arc, archived("tar", part, out_path, on_complete))
  end)
end

---@internal
---Compress `path` into `outdir` via find + zip (Unix/macOS, requires zip).
---@param path string
---@param outdir string
---@param on_complete fun(success: boolean, message: string)
function engines.zip(path, outdir, on_complete)
  local name = vim.fn.fnamemodify(path, ":t")
  local out_path = outdir .. "/" .. name .. ".zip"
  local part = part_path(out_path)
  local list_path = outdir .. "/file-list.txt"
  local parent = vim.fn.shellescape(vim.fn.fnamemodify(path, ":h"))

  local cmd_list = "find "
    .. vim.fn.shellescape(path)
    .. " -name .git -prune -o -print > "
    .. vim.fn.shellescape(list_path)
  -- zip --exclude uses shell-glob paths relative to the source root. The slash in front: `.git` itself, at any depth
  -- and also as the file a worktree or submodule has, as with tar; `foo.git/` is a folder like any other.
  local cmd_arc = "cd "
    .. parent
    .. " && zip -r "
    .. vim.fn.shellescape(part)
    .. " "
    .. vim.fn.shellescape(member(name))
    .. " --exclude '*/.git' '*/.git/*'"
  for _, pattern in ipairs(own_files(path, out_path, list_path)) do
    cmd_arc = cmd_arc .. " " .. pattern
  end

  platform.run_shell(cmd_list, function(ok1, _, err1)
    if not ok1 then
      on_complete(false, "file listing failed: " .. err1)
      return
    end
    platform.run_shell(cmd_arc, archived("zip", part, out_path, on_complete))
  end)
end

---@internal
---Quote a value for a single-quoted PowerShell string literal (SEC-03):
---PowerShell escapes an embedded quote by doubling it, and counts U+2018 to
---U+201B as quotes too (`lib.nvim.cross.powershell`). Mirrors `tree/init.lua`'s
---`q()`.
---@param s string
---@return string
local function q(s)
  return "'" .. ps_escape(tostring(s)) .. "'"
end

---@internal
---The start of both PowerShell commands: `$root`, and `Get-Packed`, which lists what goes into the archive below a
---folder. `.git` is left out by name, whatever its attributes: `Compress-Archive` only passed over a hidden one, and
---the `config` of a visible one can hold credentials. Without `-Force` other hidden entries stay out. A linked folder
---(junction, directory symlink) is left out as `Compress-Archive` left it out: one that points to a parent would never
---end. A linked file is packed with the content of its target, as `zip` does it; one whose target is gone has none and
---is left out. Cloud placeholders are reparse points without a `LinkType` and are packed. Left out as well: the files
---this module writes, and the `.part` of any run (`own_files`). No double quotes: Windows PowerShell loses them on the
---way into `-Command`.
---@param path string
---@param out_path string the archive
---@param list_path string
---@return string
local function walk_script(path, out_path, list_path)
  return table.concat({
    "$ErrorActionPreference = 'Stop';",
    "$root = (Get-Item -Force -LiteralPath " .. q(path) .. ").FullName.TrimEnd('\\');",
    "$own = @(" .. q(out_path) .. ", " .. q(list_path) .. ")",
    "| ForEach-Object { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($_) };",
    "function Test-Target($file) { try { [IO.File]::OpenRead($file).Dispose(); $true }",
    "catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { $false } catch { $true } };",
    "function Get-Packed($dir) { foreach ($item in Get-ChildItem -LiteralPath $dir) {",
    "if ($item.Name -eq '.git' -or $own -contains $item.FullName) { continue };",
    "if ($item.FullName.StartsWith($own[0] + '.', 'OrdinalIgnoreCase') -and $item.Name -match '[.][0-9]+[.]part$')",
    "{ continue };",
    "if ($item.PSIsContainer -and @('Junction', 'SymbolicLink') -contains $item.LinkType) { continue };",
    "if ($item.LinkType -eq 'SymbolicLink' -and -not (Test-Target $item.FullName)) { continue };",
    "$item; if ($item.PSIsContainer) { Get-Packed $item.FullName } } };",
  }, " ")
end

---@internal
---Compress `path` into `outdir` via PowerShell and .NET's zip classes (Windows).
---@param path string
---@param outdir string
---@param on_complete fun(success: boolean, message: string)
function engines.powershell(path, outdir, on_complete)
  local name = vim.fn.fnamemodify(path, ":t")
  local out_path = outdir .. "\\" .. name .. ".zip"
  local part = part_path(out_path)
  -- Unlike `out_path` above (only ever seen by a real PowerShell command
  -- string), this one goes straight into `vim.fn.writefile` below -- real
  -- Lua-side I/O, which Neovim resolves the same way on every host, so it
  -- gets the same "/" the tar/zip engines already use for their own
  -- `list_path`, not the shell-facing backslash.
  local list_path = outdir .. "/file-list.txt"
  local walk = walk_script(path, out_path, list_path)

  -- The listing is written from Lua rather than piped into Out-File. Out-File
  -- defaults to UTF-16LE with a BOM in Windows PowerShell -- verified, not
  -- assumed -- so file-list.txt came out as wide characters while the Unix
  -- engines, redirecting through sh, wrote plain UTF-8 for the same listing.
  -- `-Encoding utf8` would only trade that for a UTF-8 BOM; writing it here
  -- gives all three engines byte-identical output. The names come as UTF-8 bytes: PowerShell's own output is in the
  -- code page of the console, where an umlaut is another byte and a name in another script is only question marks.
  local cmd_list = table.concat({
    walk,
    "$out = [Console]::OpenStandardOutput();",
    "Get-Packed $root | ForEach-Object {",
    "$line = [Text.Encoding]::UTF8.GetBytes($_.FullName + [char]10); $out.Write($line, 0, $line.Length) };",
    "$out.Flush()",
  }, " ")
  -- Entry by entry: `Compress-Archive` takes a whole folder and cannot leave anything inside it out. As there, the
  -- folder's name leads every entry, and a folder gets an entry of its own when nothing in it is packed: it is empty, or
  -- holds only a `.git` or a link.
  local cmd_arc = table.concat({
    walk,
    "Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem;",
    "$part = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath("
      .. q(part)
      .. ");",
    "[IO.File]::Delete($part);",
    "$zip = [IO.Compression.ZipFile]::Open($part, 'Create');",
    "try { Get-Packed $root | ForEach-Object {",
    "$entry = "
      .. q(name .. "/")
      .. " + $_.FullName.Substring($root.Length + 1).Replace('\\', '/');",
    "if (-not $_.PSIsContainer) {",
    "$null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $_.FullName, $entry) }",
    "elseif (-not (Get-Packed $_.FullName | Select-Object -First 1)) { $null = $zip.CreateEntry($entry + '/') }",
    "} } finally { $zip.Dispose() }",
  }, " ")

  platform.run_shell(cmd_list, function(ok1, listing, err1)
    if not ok1 then
      on_complete(false, "file listing failed: " .. err1)
      return
    end

    local lines = {}
    for line in (listing or ""):gmatch("[^\r\n]+") do
      lines[#lines + 1] = line
    end

    -- pcall: from Lua, `writefile` raises E482 for a target it cannot open.
    local ok_write, res = pcall(vim.fn.writefile, lines, list_path)
    if not ok_write or res ~= 0 then
      on_complete(false, "file listing failed: cannot write " .. list_path)
      return
    end
    platform.run_shell(cmd_arc, archived("powershell", part, out_path, on_complete))
  end)
end

---@internal
---Run `go` at once, or after a yes where a file it writes is there. One question for all of them; without a UI, or
---after a No, nothing is written and `on_complete` hears it.
---@param files string[]  what the run writes
---@param on_complete fun(success: boolean, message: string, cancelled: boolean|nil)
---@param go fun()
local function after_yes(files, on_complete, go)
  local there = vim.tbl_filter(function(file)
    return uv.fs_lstat(file) ~= nil
  end, files)
  if #there == 0 then
    return go()
  end
  local listed = table.concat(there, "\n")
  if #vim.api.nvim_list_uis() == 0 then
    on_complete(
      false,
      "not overwritten (to overwrite: :Insights! compress), there already:\n" .. listed
    )
    return
  end
  require("lib.nvim.ui.dialog").ask({
    question = listed .. "\nOverwrite?",
    default = 2,
    kind = "danger",
    on_answer = function(yes)
      if yes then
        go()
      else
        on_complete(false, "cancelled, nothing overwritten", true)
      end
    end,
  })
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

---Compress `path` using the engine and outdir from `cfg`.
---Runs asynchronously; calls on_complete(success, message) when done.
---@param path        string  Absolute directory to compress.
---@param cfg         table   The compress config block. `overwrite = false` asks before the archive or file-list.txt
---                           of an earlier run is replaced (`:Insights compress` sets it, `!` does not).
---@param on_complete fun(success: boolean, message: string, cancelled: boolean|nil)
function M.compress(path, cfg, on_complete)
  -- `:Insights compress <dir>` comes through `fnamemodify(..., ":p")`, which ends a directory in a slash; the name
  -- (`:t`) of such a path is empty, and so were the archive's name and the member handed to the archiver.
  path = path:gsub("[/\\]+$", "")
  if path == "" or path:match("^%a:$") then
    on_complete(false, "cannot compress the root of a file system")
    return
  end
  -- Before the output folder is made: with the default `outdir` it lies inside `path`, so a mistyped one was created
  -- by that `mkdir -p`, packed empty and reported as done.
  if vim.fn.isdirectory(path) == 0 then
    on_complete(false, "not a directory: " .. path)
    return
  end
  path = long_name(path)

  -- `type(...) == "string"` first: `cfg.engine or "auto"` alone only catches
  -- nil/false -- a truthy non-string (e.g. `engine = true`) survives it and
  -- then crashes the "unknown compress engine" message below via string
  -- concatenation. Degrade to "auto" instead (ERR-22).
  local engine = type(cfg.engine) == "string" and cfg.engine or "auto"
  if engine == "auto" then
    engine = platform.is_windows() and "powershell" or "tar"
  end

  local runner = engines[engine]
  if not runner then
    on_complete(
      false,
      "unknown compress engine: '" .. engine .. "' — valid: auto | tar | zip | powershell"
    )
    return
  end

  local outdir, err = resolve_outdir(path, cfg.outdir or "")
  if not outdir then
    on_complete(false, err or "unknown error")
    return
  end

  local function run()
    notify.info(string.format("engine=%s  out=%s", engine, outdir))
    runner(path, outdir, on_complete)
  end
  if cfg.overwrite ~= false then
    return run()
  end
  local archive = outdir
    .. "/"
    .. vim.fn.fnamemodify(path, ":t")
    .. (engine == "tar" and ".tar.gz" or ".zip")
  after_yes({ archive, outdir .. "/file-list.txt" }, on_complete, run)
end

return M
