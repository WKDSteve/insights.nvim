---@module 'insights.compress'
---@brief Async project compression for :Insights compress.
---
--- Supported engines:
---   "tar"        — find + tar  → .tar.gz   (Unix/macOS)
---   "zip"        — find + zip  → .zip      (Unix/macOS, requires zip)
---   "powershell" — Compress-Archive → .zip (Windows)
---   "auto"       — tar on Unix, powershell on Windows (default)
---
--- outdir resolution (compress.outdir in config):
---   ""  (default) → <path>/compressed/    (inside the project directory)
---   non-empty     → <outdir>/<name>-compressed/

local platform = require("insights.util.platform")
local notify = require("insights.util.notify").create("[insights.compress]")
local expand_path = require("lib.nvim.cross.fs.expand_path")
local ps_escape = require("lib.nvim.cross.powershell").escape_single

local M = {}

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
    outdir = expand_path(cfg_outdir) .. sep .. name .. "-compressed"
  end
  local ok = pcall(vim.fn.mkdir, outdir, "p")
  if not ok then
    return nil, "could not create output directory: " .. outdir
  end
  return outdir, nil
end

-- ---------------------------------------------------------------------------
-- Engine implementations
-- ---------------------------------------------------------------------------

local engines = {}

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
---these files, not the folder: `compressed/` may be the project's own.
---@param path string
---@param files string[] absolute paths
---@return string[]
local function own_files(path, files)
  local out = {}
  for _, file in ipairs(files) do
    if file:sub(1, #path + 1) == path .. "/" then
      local name = member(vim.fn.fnamemodify(path, ":t")) .. file:sub(#path + 1)
      -- The archivers read a pattern: `[x]` in a directory name has to stand for itself.
      out[#out + 1] = vim.fn.shellescape((name:gsub("[%*%?%[%]\\]", "\\%0")))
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
  local list_path = outdir .. "/file-list.txt"
  local parent = vim.fn.shellescape(vim.fn.fnamemodify(path, ":h"))

  local cmd_list = "find "
    .. vim.fn.shellescape(path)
    .. " -not -path '*/.git/*' > "
    .. vim.fn.shellescape(list_path)
  -- A bare name: tar matches the pattern against the member names (`<name>/.git/...`), so the absolute path that
  -- stood here never matched and the whole repository history went into the archive.
  local cmd_arc = "tar --exclude=" .. vim.fn.shellescape(".git")
  for _, pattern in ipairs(own_files(path, { out_path, list_path })) do
    cmd_arc = cmd_arc .. " --exclude=" .. pattern
  end
  cmd_arc = cmd_arc
    .. " -czf "
    .. vim.fn.shellescape(out_path)
    .. " -C "
    .. parent
    .. " "
    .. vim.fn.shellescape(member(name))

  platform.run_shell(cmd_list, function(ok1, _, err1)
    if not ok1 then
      on_complete(false, "file listing failed: " .. err1)
      return
    end
    platform.run_shell(cmd_arc, function(ok2, _, err2)
      if not ok2 then
        on_complete(false, "tar failed: " .. err2)
      else
        on_complete(true, "compressed → " .. out_path)
      end
    end)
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
  local list_path = outdir .. "/file-list.txt"
  local parent = vim.fn.shellescape(vim.fn.fnamemodify(path, ":h"))

  local cmd_list = "find "
    .. vim.fn.shellescape(path)
    .. " -not -path '*/.git/*' > "
    .. vim.fn.shellescape(list_path)
  -- zip --exclude uses shell-glob paths relative to the source root
  local cmd_arc = "cd "
    .. parent
    .. " && zip -r "
    .. vim.fn.shellescape(out_path)
    .. " "
    .. vim.fn.shellescape(member(name))
    .. " --exclude '*.git/*'"
  for _, pattern in ipairs(own_files(path, { out_path, list_path })) do
    cmd_arc = cmd_arc .. " " .. pattern
  end

  platform.run_shell(cmd_list, function(ok1, _, err1)
    if not ok1 then
      on_complete(false, "file listing failed: " .. err1)
      return
    end
    platform.run_shell(cmd_arc, function(ok2, _, err2)
      if not ok2 then
        on_complete(false, "zip failed: " .. err2)
      else
        on_complete(true, "compressed → " .. out_path)
      end
    end)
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
---Compress `path` into `outdir` via PowerShell's Compress-Archive (Windows).
---@param path string
---@param outdir string
---@param on_complete fun(success: boolean, message: string)
function engines.powershell(path, outdir, on_complete)
  local name = vim.fn.fnamemodify(path, ":t")
  local out_path = outdir .. "\\" .. name .. ".zip"
  -- Unlike `out_path` above (only ever seen by a real PowerShell command
  -- string), this one goes straight into `vim.fn.writefile` below -- real
  -- Lua-side I/O, which Neovim resolves the same way on every host, so it
  -- gets the same "/" the tar/zip engines already use for their own
  -- `list_path`, not the shell-facing backslash.
  local list_path = outdir .. "/file-list.txt"

  -- The listing is written from Lua rather than piped into Out-File. Out-File
  -- defaults to UTF-16LE with a BOM in Windows PowerShell -- verified, not
  -- assumed -- so file-list.txt came out as wide characters while the Unix
  -- engines, redirecting through sh, wrote plain UTF-8 for the same listing.
  -- `-Encoding utf8` would only trade that for a UTF-8 BOM; writing it here
  -- gives all three engines byte-identical output.
  local cmd_list = table.concat({
    "Get-ChildItem -Recurse -Path " .. q(path),
    "| Where-Object { $_.FullName -notlike '*\\.git\\*' }",
    "| Select-Object -ExpandProperty FullName",
  }, " ")
  local cmd_arc = "Compress-Archive -Path "
    .. q(path)
    .. " -DestinationPath "
    .. q(out_path)
    .. " -Force"

  platform.run_shell(cmd_list, function(ok1, listing, err1)
    if not ok1 then
      on_complete(false, "file listing failed: " .. err1)
      return
    end

    local lines = {}
    for line in (listing or ""):gmatch("[^\r\n]+") do
      lines[#lines + 1] = line
    end

    if vim.fn.writefile(lines, list_path) ~= 0 then
      on_complete(false, "file listing failed: cannot write " .. list_path)
      return
    end
    platform.run_shell(cmd_arc, function(ok2, _, err2)
      if not ok2 then
        on_complete(false, "Compress-Archive failed: " .. err2)
      else
        on_complete(true, "compressed → " .. out_path)
      end
    end)
  end)
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

---Compress `path` using the engine and outdir from `cfg`.
---Runs asynchronously; calls on_complete(success, message) when done.
---@param path        string  Absolute directory to compress.
---@param cfg         table   The compress config block.
---@param on_complete fun(success: boolean, message: string)
function M.compress(path, cfg, on_complete)
  -- `:Insights compress <dir>` comes through `fnamemodify(..., ":p")`, which ends a directory in a slash; the name
  -- (`:t`) of such a path is empty, and so were the archive's name and the member handed to the archiver.
  path = path:gsub("[/\\]+$", "")
  if path == "" or path:match("^%a:$") then
    on_complete(false, "cannot compress the root of a file system")
    return
  end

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

  notify.info(string.format("engine=%s  out=%s", engine, outdir))
  runner(path, outdir, on_complete)
end

return M
