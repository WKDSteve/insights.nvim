---@module 'insights.tree'
---@brief Async file tree writer, file counter, and clipboard copy.
local M = {}

local platform = require("insights.util.platform")
local config = require("insights.config")
local ps_escape = require("lib.nvim.cross.powershell").escape_single
local mkdirp = require("lib.nvim.fs.mkdirp")

local fn = vim.fn

-- The exit status of the Unix listing command when `find` reported errors (an unreadable folder, say): what it could
-- list is on stdout all the same. Its other failures end with another status.
local FIND_FAILED = 3

---@internal
---The lines of a listing.
---@param listing string|nil
---@return string[]
local function listed(listing)
  local lines = {}
  for line in (listing or ""):gmatch("[^\r\n]+") do
    lines[#lines + 1] = line
  end
  return lines
end

---@internal
---What `find` complained about, in one line.
---@param stderr string|nil
---@return string
local function find_error(stderr)
  local errors = {}
  for line in (stderr or ""):gmatch("[^\r\n]+") do
    if line:find("find: ", 1, true) then
      errors[#errors + 1] = line
    end
  end
  if #errors == 0 then
    return "find reported an error"
  elseif #errors == 1 then
    return errors[1]
  end
  return ("%s, and %d more"):format(errors[1], #errors - 1)
end

---@internal
---Current working directory + derived project name, or an error.
---@return string|nil cwd
---@return string|nil proj
---@return string|nil err
local function current_project()
  local cwd = fn.getcwd()
  if type(cwd) ~= "string" or cwd == "" then
    return nil, nil, "invalid cwd"
  end
  local proj = fn.fnamemodify(cwd, ":t")
  if not proj or proj == "" then
    return nil, nil, "failed to derive project name"
  end
  return cwd, proj, nil
end

---@internal
---Resolve `cfg.outdir` for the tree feature. Both it and outfile_fmt below
---are scalar leaves, so config.setup()'s sanitize() never validates them --
---a mistyped value (e.g. a table) would otherwise crash outright instead of
---degrading to the default (ERR-22). Shared by write_tree() (which passes
---this straight to mkdirp(), which wants a string) and output_path() below,
---rather than duplicating the guard at both call sites.
---@param cfg table
---@return string
local function resolved_outdir(cfg)
  return type(cfg.outdir) == "string" and cfg.outdir or (fn.stdpath("state") .. "/insights/tree")
end

---@internal
---Resolve the configured tree output path for a project name.
---@param proj string
---@return string
local function output_path(proj)
  local cfg = config.get().tree
  -- outfile_fmt fails first in practice since ":gsub" is a method call on
  -- what may not be a string (ERR-22, same scalar-leaf gap as outdir above).
  local outfile_fmt = type(cfg.outfile_fmt) == "string" and cfg.outfile_fmt or "%s-tree.txt"
  return resolved_outdir(cfg)
    .. "/"
    .. (
      outfile_fmt:gsub("%%s", function()
        return proj -- a function: in a replacement string `%` is special
      end)
    )
end

---@internal
---Build a shell command that lists relative file paths in the project.
---@param cwd     string
---@param exclude string[]
---@return string
local function build_tree_cmd(cwd, exclude)
  if not platform.is_windows() then
    local parts = { "find", fn.shellescape(cwd), "-type f" }
    -- `find -path` sees the absolute path. A leading `*` is meant for what lies below the project, so it starts
    -- there: otherwise a project under `~/node_modules/x` or `~/.cache/x` excludes itself.
    local below = cwd:gsub("[%*%?%[%]\\]", "\\%0")
    for _, p in ipairs(exclude) do
      p = p:sub(1, 1) == "*" and below .. p or p
      parts[#parts + 1] = "-not -path " .. fn.shellescape(p)
    end
    parts[#parts + 1] = "-print"
    -- `sed` BRE escapes a metacharacter with `\`, not the `%` this used to
    -- prefix every non-word character with -- `%` is an ordinary literal to
    -- sed, so that produced a pattern that could never match the real path.
    -- Only escape what BRE (and this command's own `#` delimiter) actually
    -- treats specially; `+`, `?`, `(`, `)`, `{`, `}`, `|` are literal in BRE
    -- unescaped and must stay that way -- GNU sed gives backslash-escaped
    -- versions of those a special meaning instead.
    local escaped_cwd = cwd:gsub("([%.%*%[%]%^%$\\#])", "\\%1")
    -- A pipeline ends with the status of its last command, so an error of `find` would be lost in `| sed | sort`.
    -- Its output is held back instead, which keeps the status (`pipefail` is not in every `sh`).
    return "out=$("
      .. table.concat(parts, " ")
      .. "); rc=$?; printf '%s\\n' \"$out\" | sed -e "
      .. fn.shellescape("s#^" .. escaped_cwd .. "/##")
      .. ' | sort || exit 1; [ "$rc" -eq 0 ] || exit '
      .. FIND_FAILED
  end

  -- PowerShell
  local function q(s)
    -- U+2018..U+201B count as quotes to PowerShell too, hence the lib helper.
    return "'" .. ps_escape(tostring(s)) .. "'"
  end
  local regexes = {}
  for _, g in ipairs(exclude) do
    -- `-match $r` is a .NET regex, which escapes a metacharacter with `\`, not
    -- Lua-pattern-style `%`. The replacement below used to prepend a literal
    -- `%` to each one -- `%.git` isn't special to .NET's engine, it just
    -- matches a literal `%` followed by "git" -- so every glob containing a
    -- metacharacter (a leading dot is universal: `.git`, `.cache`, ...) never
    -- matched and `:Insights tree`/`count` listed the excluded tree in full
    -- on Windows.
    --
    -- The escaped set also has to include `{`, `}`, `|` and a literal `\`
    -- itself: .NET treats unescaped `{`/`}` as a quantifier (silently
    -- changing what matches, e.g. `*/cache{1,2}/*`) and `|` as alternation,
    -- while a bare `\` followed by an ordinary letter -- exactly what a
    -- user typing a Windows-style exclude with native separators would
    -- write, e.g. `*\legacy\*` -- makes `-match` throw
    -- "Unrecognized escape sequence" outright, failing the whole filter
    -- rather than just this one pattern.
    local r =
      g:gsub("([%^%$%(%)%%%.%[%]%+%-%?{}|\\])", "\\%1"):gsub("%*", ".*"):gsub("/", "[\\\\/]")
    regexes[#regexes + 1] = r
  end

  local ps = {
    "$ErrorActionPreference='Stop'",
    "$cwd=[IO.Path]::GetFullPath(" .. q(cwd) .. ")",
    "$files=Get-ChildItem -LiteralPath $cwd -Recurse -File -ErrorAction SilentlyContinue"
      .. " | Select-Object -ExpandProperty FullName",
  }
  if #regexes > 0 then
    ps[#ps + 1] = "$rx=@(" .. table.concat(vim.tbl_map(q, regexes), ",") .. ")"
    ps[#ps + 1] =
      -- Below the project only for a pattern with a leading `*`, as on Unix above.
      "$files=$files|Where-Object{ $f=$_; $l=$f.Substring($cwd.Length);" .. " foreach($r in $rx){ $s=if($r.StartsWith('.*')){$l}else{$f};" .. " if($s -match $r){return $false} }; $true }"
  end
  ps[#ps + 1] =
    "$rel=$files|ForEach-Object{ $_.Substring($cwd.Length+1) -replace '\\\\','/' }|Sort-Object"
  -- As UTF-8 bytes, as in `insights.compress`: PowerShell's own output is in the code page of the console, where an
  -- umlaut is another byte and a name in another script is only question marks.
  ps[#ps + 1] = "$out=[Console]::OpenStandardOutput()"
  ps[#ps + 1] = "$rel|ForEach-Object{ $b=[Text.Encoding]::UTF8.GetBytes($_+[char]10);"
    .. " $out.Write($b,0,$b.Length) }"
  ps[#ps + 1] = "$out.Flush()"
  return table.concat(ps, "; ")
end

---Write the project file tree to the configured output file.
---Callback: (success, message, out_path|nil)
---@param callback fun(success:boolean, msg:string, path:string|nil)
function M.write_tree(callback)
  local cfg = config.get().tree
  local cwd, proj, err = current_project()
  if not cwd then
    callback(false, err or "cwd error", nil)
    return
  end

  -- resolved_outdir() guards against a wrong-type cfg.outdir (e.g. a table),
  -- which mkdirp() would reject as a non-string path (ERR-22).
  local ok, derr = mkdirp(resolved_outdir(cfg))
  if not ok then
    callback(false, "cannot create outdir: " .. tostring(derr), nil)
    return
  end

  -- current_project() only ever returns proj alongside a truthy cwd (see its
  -- own branches above), so cwd being non-nil here guarantees proj is too.
  ---@cast proj string
  local out = output_path(proj)

  -- The listing is captured and written from Lua rather than redirected with
  -- `> file` in the shell, for the same reason count_files does its own
  -- counting: the redirect is not the same operation on both platforms. On
  -- Windows the shell is `powershell -Command` (see lib.nvim.cross.run.shell),
  -- where `>` is an alias for Out-File and writes **UTF-16LE with a BOM** --
  -- verified, not assumed. The tree file came out as wide characters, which is
  -- not what anything downstream reads. Writing it here is one encoding on
  -- every platform, and it drops a shellescape that was quoting for cmd.exe
  -- while the command around it was quoting for PowerShell.
  local cmd = build_tree_cmd(cwd, cfg.exclude_patterns)

  platform.run_shell(cmd, function(success, listing, stderr, code)
    local lines = listed(listing)
    -- A list that lacks what `find` could not read is still written, but not announced as the tree.
    local partial = code == FIND_FAILED and #lines > 0
    if not success and not partial then
      callback(false, "tree write failed: " .. (stderr or ""), out)
      return
    end

    -- pcall: from Lua, `writefile` raises E482 for a target it cannot open.
    local ok_write, res = pcall(fn.writefile, lines, out)
    if not ok_write or res ~= 0 then
      callback(false, "tree write failed: cannot write " .. out, out)
      return
    end
    if partial then
      callback(
        false,
        ("tree written, but incomplete: %s (%s)"):format(out, find_error(stderr)),
        out
      )
      return
    end
    callback(true, "tree written: " .. out, out)
  end)
end

---Count project files.
---Callback: (success, message, count|nil)
---@param callback fun(success:boolean, msg:string, count:integer|nil)
function M.count_files(callback)
  local cfg = config.get().tree
  local cwd, _, err = current_project()
  if not cwd then
    callback(false, err or "cwd error", nil)
    return
  end

  -- Count lines of the tree listing directly in Lua rather than piping to an
  -- external `wc` — on Windows that only works by coincidence when a Unix
  -- toolchain (e.g. Git for Windows) happens to be on PATH.
  local cmd = build_tree_cmd(cwd, cfg.exclude_patterns)
  platform.run_shell(cmd, function(success, out, stderr, code)
    local n = #listed(out)
    if code == FIND_FAILED and n > 0 then
      callback(false, ("files: %d, incomplete (%s)"):format(n, find_error(stderr)), n)
      return
    end
    if not success then
      callback(false, "count failed: " .. (stderr or ""), nil)
      return
    end
    callback(true, string.format("files: %d", n), n)
  end)
end

---Copy the generated tree file to system clipboard.
---Callback: (success, message)
---@param callback fun(success:boolean, msg:string)
function M.copy_to_clipboard(callback)
  local _, proj, err = current_project()
  if not proj then
    callback(false, err or "cwd error")
    return
  end

  local out = output_path(proj)
  if fn.filereadable(out) == 0 then
    callback(false, "tree file not found: " .. out)
    return
  end

  local ok_r, lines = pcall(fn.readfile, out)
  if ok_r and type(lines) == "table" then
    platform.copy_to_clipboard(table.concat(lines, "\n"), function(ok)
      if ok then
        callback(true, "tree copied to clipboard")
      else
        callback(false, "clipboard backend unavailable")
      end
    end)
    return
  end
  callback(false, "clipboard backend unavailable")
end

M._internal = { build_tree_cmd = build_tree_cmd }

return M
