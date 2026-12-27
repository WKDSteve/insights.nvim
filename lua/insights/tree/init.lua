---@module 'insights.tree'
---@brief Async file tree writer, file counter, and clipboard copy.
local M = {}

local platform = require("insights.util.platform")
local config = require("insights.config")
local names = require("insights.tree.names")
local ps_escape = require("lib.nvim.cross.powershell").escape_single
local mkdirp = require("lib.nvim.fs.mkdirp")

local fn = vim.fn

-- The exit status of the listing command when `find` or `Get-ChildItem` reported errors (an unreadable folder, say):
-- what it could list is on stdout all the same. Its other failures end with another status.
local LIST_FAILED = 3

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
---What `find` or `Get-ChildItem` complained about, in one line.
---@param stderr string|nil
---@return string
local function list_error(stderr)
  local errors = {}
  for line in (stderr or ""):gmatch("[^\r\n]+") do
    if line:find("find: ", 1, true) or line:find("Get-ChildItem: ", 1, true) then
      errors[#errors + 1] = line
    end
  end
  if #errors == 0 then
    return "the listing reported an error"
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
---Resolve `cfg.outdir` and `cfg.outfile_fmt`. Both are scalar leaves, so
---config.setup()'s sanitize() never validates them -- a mistyped value (e.g. a
---table) would otherwise crash outright instead of degrading to the default
---(ERR-22): mkdirp() wants a string, and outfile_fmt gets a method call.
---@param cfg table
---@return string outdir
---@return string outfile_fmt
local function tree_files(cfg)
  local outdir = type(cfg.outdir) == "string" and cfg.outdir
    or (fn.stdpath("state") .. "/insights/tree")
  local outfile_fmt = type(cfg.outfile_fmt) == "string" and cfg.outfile_fmt or "%s-tree.txt"
  return outdir, outfile_fmt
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
      .. LIST_FAILED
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
    -- What it cannot list is left out without a word unless the errors are collected: they are reported at the end.
    "$files=Get-ChildItem -LiteralPath $cwd -Recurse -File -ErrorAction SilentlyContinue -ErrorVariable failed"
      .. " | Select-Object -ExpandProperty FullName",
  }
  if #regexes > 0 then
    ps[#ps + 1] = "$rx=@(" .. table.concat(vim.tbl_map(q, regexes), ",") .. ")"
    -- Whether the path `$f` stays. Below the project only for a pattern with a leading `*`, as on Unix above.
    local stays = "$l=$f.Substring($cwd.Length); foreach($r in $rx){ $s=if($r.StartsWith('.*')){$l}else{$f};"
      .. " if($s -match $r){return $false} }; $true"
    ps[#ps + 1] = "$files=$files|Where-Object{ $f=$_; " .. stays .. " }"
    -- A folder that could not be listed and whose files are all excluded leaves nothing out of the tree.
    ps[#ps + 1] = "$failed=@($failed|Where-Object{ $f=[string]$_.TargetObject+'\\';"
      .. " if($f.Length -le $cwd.Length){return $true}; "
      .. stays
      .. " })"
  end
  ps[#ps + 1] =
    "$rel=$files|ForEach-Object{ $_.Substring($cwd.Length+1) -replace '\\\\','/' }|Sort-Object"
  -- As UTF-8 bytes, as in `insights.compress`: PowerShell's own output is in the code page of the console, where an
  -- umlaut is another byte and a name in another script is only question marks.
  ps[#ps + 1] = "$out=[Console]::OpenStandardOutput()"
  ps[#ps + 1] = "$rel|ForEach-Object{ $b=[Text.Encoding]::UTF8.GetBytes($_+[char]10);"
    .. " $out.Write($b,0,$b.Length) }"
  ps[#ps + 1] = "$out.Flush()"
  -- As `find` on Unix: the complaints on stderr, and a status of its own.
  ps[#ps + 1] = "if($failed.Count){ $err=[Console]::OpenStandardError(); $failed|ForEach-Object{"
    .. " $b=[Text.Encoding]::UTF8.GetBytes('Get-ChildItem: '+($_.Exception.Message -replace '\\s+',' ').Trim()+[char]10);"
    .. " $err.Write($b,0,$b.Length) }; $err.Flush(); exit "
    .. LIST_FAILED
    .. " }"
  return table.concat(ps, "; ")
end

---Write the project file tree to the configured output file.
---Callback: (success, message, out_path|nil)
---@param callback fun(success:boolean, msg:string, path:string|nil)
function M.write_tree(callback)
  local cfg = config.get().tree
  local cwd, _, err = current_project()
  if not cwd then
    callback(false, err or "cwd error", nil)
    return
  end

  local outdir, outfile_fmt = tree_files(cfg)
  local ok, derr = mkdirp(outdir)
  if not ok then
    callback(false, "cannot create outdir: " .. tostring(derr), nil)
    return
  end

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
    -- A list that lacks what could not be read is still written, but not announced as the tree.
    local partial = code == LIST_FAILED and #lines > 0
    if not success and not partial then
      local would_be = names.path(outdir, outfile_fmt, cwd)
      callback(false, "tree write failed: " .. (stderr or ""), would_be)
      return
    end

    -- The name is chosen now and recorded only for a file that was written.
    local out, written = names.write(outdir, outfile_fmt, cwd, function(path)
      -- pcall: from Lua, `writefile` raises E482 for a target it cannot open.
      local ok_write, res = pcall(fn.writefile, lines, path)
      return ok_write and res == 0
    end)
    if not written then
      callback(false, "tree write failed: cannot write " .. out, out)
      return
    end
    if partial then
      callback(
        false,
        ("tree written, but incomplete: %s (%s)"):format(out, list_error(stderr)),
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
    if code == LIST_FAILED and n > 0 then
      callback(false, ("files: %d, incomplete (%s)"):format(n, list_error(stderr)), n)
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
  local cwd, _, err = current_project()
  if not cwd then
    callback(false, err or "cwd error")
    return
  end

  -- Only the file written for this project: one of the same name may belong to another.
  local outdir, outfile_fmt = tree_files(config.get().tree)
  local out = names.find(outdir, outfile_fmt, cwd)
  if not out then
    callback(false, "no tree for this project yet (run :Insights tree first)")
    return
  end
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
