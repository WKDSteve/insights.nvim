---@module 'insights.patterns'
---@brief The design patterns of a project as a table: which module holds which pattern, with the confidence.
---@description
--- Only displays. The detection is `lib.nvim.patterns.detect` (one implementation for every consumer); this module
--- adds the module name of a file, the sorting, the text table and the jump to the place. The confidence is taken over
--- as it comes and never re-rated; a finding under `LOW` is marked `?` but never left out.
---
--- `scan` is synchronous (about 1 s for 100 files, 4 s for 700): `M.scan_async` runs it in a headless Neovim of its
--- own (`scripts/insights.lua patterns --format=json`) so the editor is not blocked while it works.

local M = {}

---Under this the shape is only a guess (bare `{ from, to }` rows and the like): shown, but marked.
M.LOW = 0.6

---@class Insights.Patterns.Row
---@field module string      module of the file (`insights.cli`), the path without `lua/` and `.lua`
---@field pattern string
---@field file string        path relative to the root, `/` separators
---@field line integer
---@field confidence number  0..1, as `lib.nvim.patterns.detect` gave it
---@field uses_lib boolean   true: requires the `lib.nvim` module of the pattern; false: built by hand
---@field lib_module? string the `lib.nvim` module it uses
---@field variant? string
---@field symbol? string
---@field reason? string
---@field low boolean        confidence under `M.LOW`

---`lua/insights/cli.lua` -> `insights.cli`, `lua/insights/init.lua` -> `insights`; a file outside `lua/` keeps its path.
---@param file string  relative, `/` separators
---@return string
function M.module_of(file)
  local name = file:gsub("%.lua$", "")
  local inside = name:match("^lua/(.*)$") or name:match("/lua/(.*)$")
  name = inside or name
  name = name:gsub("/init$", ""):gsub("^init$", "")
  if name == "" then
    return file
  end
  return (name:gsub("/", "."))
end

---Findings of `lib.nvim.patterns.detect` as rows, sorted by module, then line, then pattern.
---@param findings table[]
---@return Insights.Patterns.Row[]
function M.rows(findings)
  local rows = {}
  for _, f in ipairs(findings or {}) do
    local conf = tonumber(f.confidence) or 0
    rows[#rows + 1] = {
      module = M.module_of(f.path),
      pattern = f.pattern,
      file = f.path,
      line = f.line or 1,
      confidence = conf,
      uses_lib = f.uses_lib == true,
      lib_module = f.module,
      variant = f.variant,
      symbol = f.symbol,
      reason = f.reason,
      low = conf < M.LOW,
    }
  end
  table.sort(rows, function(a, b)
    if a.module ~= b.module then
      return a.module < b.module
    end
    if a.line ~= b.line then
      return a.line < b.line
    end
    return a.pattern < b.pattern
  end)
  return rows
end

---Scan `root` in this process (blocks for the duration of the scan; the editor goes through `scan_async`).
---@param root string
---@return Insights.Patterns.Row[]|nil rows
---@return string|nil err
function M.scan(root)
  local ok, detect = pcall(require, "lib.nvim.patterns.detect")
  if not ok then
    return nil, "lib.nvim.patterns.detect is not available (update lib.nvim)"
  end
  local findings, reason = detect.scan(root)
  if not findings then
    return nil, reason or "scan failed"
  end
  return M.rows(findings)
end

---The checkout of lib.nvim in the runtimepath, for the child Neovim (it starts with `-u NONE`).
---@return string|nil
local function lib_dir()
  local hit = vim.api.nvim_get_runtime_file("lua/lib/nvim/patterns/detect/init.lua", false)[1]
  if not hit then
    return nil
  end
  return (vim.fs.normalize(hit):gsub("/lua/lib/nvim/patterns/detect/init%.lua$", ""))
end

---@return string
local function plugin_root()
  local src = debug.getinfo(1, "S").source:sub(2)
  return (vim.fs.normalize(src):gsub("/lua/insights/patterns/init%.lua$", ""))
end

---Parse the `--format=json` document of the `patterns` command.
---@param stdout string
---@return Insights.Patterns.Row[]|nil rows
---@return string|nil err
function M.parse_json(stdout)
  local ok, doc = pcall(vim.json.decode, stdout or "")
  if not ok or type(doc) ~= "table" or type(doc.items) ~= "table" then
    return nil, "the patterns scan gave no result"
  end
  local rows = {}
  for _, it in ipairs(doc.items) do
    rows[#rows + 1] = {
      module = it.module,
      pattern = it.pattern,
      file = it.file,
      line = it.line or 1,
      confidence = it.confidence or 0,
      uses_lib = it.uses_lib == true,
      lib_module = it.lib_module,
      variant = it.variant,
      symbol = it.symbol,
      reason = it.reason,
      low = it.low == true,
    }
  end
  return rows
end

---Scan `root` in a headless Neovim of its own and hand the rows to `cb` on the main loop; returns at once.
---@param root string
---@param cb fun(rows: Insights.Patterns.Row[]|nil, err: string|nil)
---@param opts? { cmd?: string[] }  `cmd` replaces the child command (tests)
---@return table|nil handle  from `vim.system`
function M.scan_async(root, cb, opts)
  local cmd = opts and opts.cmd
  if not cmd then
    cmd = {
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-l",
      plugin_root() .. "/scripts/insights.lua",
      "patterns",
      "--format=json",
      -- `D:` alone is the current folder of that drive, not its root
      "--root=" .. (root:find("^%a:$") and root .. "/" or root),
    }
  end
  local env = {}
  local lib = lib_dir()
  if lib then
    env.LIB_NVIM_DIR = lib
  end
  local ok, handle = pcall(vim.system, cmd, { text = true, env = env }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local msg = vim.trim(res.stderr or "")
        cb(nil, msg ~= "" and msg or ("the patterns scan exited with code " .. res.code))
        return
      end
      local rows, err = M.parse_json(res.stdout)
      cb(rows, err)
    end)
  end)
  if not ok then
    vim.schedule(function()
      cb(nil, "cannot start the patterns scan: " .. tostring(handle))
    end)
    return nil
  end
  return handle
end

---@param conf number
---@return string
local function conf_text(conf)
  return ("%.2f"):format(conf)
end

---The table as text lines: location first (`gf` of the scratch view follows `path:line`), then module, pattern,
---confidence, source (`lib` or `own`). A finding under `LOW` carries a `?` after its confidence.
---@param rows Insights.Patterns.Row[]
---@param root string
---@param abs_paths? boolean  write absolute locations (the root is not the working directory, so `gf` finds them)
---@return string[]
function M.format_lines(rows, root, abs_paths)
  local modules, low, own = {}, 0, 0
  local body = {}
  for _, r in ipairs(rows) do
    modules[r.module] = true
    low = r.low and low + 1 or low
    own = r.uses_lib and own or own + 1
    local where = (abs_paths and (root .. "/" .. r.file) or r.file) .. ":" .. r.line
    body[#body + 1] = {
      where,
      r.module,
      r.pattern .. (r.variant and (" (" .. r.variant .. ")") or ""),
      conf_text(r.confidence) .. (r.low and " ?" or ""),
      r.uses_lib and "lib" or "own",
    }
  end

  local head = { "Location", "Module", "Pattern", "Confidence", "Source" }
  local width = {}
  for i, h in ipairs(head) do
    width[i] = #h
  end
  for _, row in ipairs(body) do
    for i = 1, 4 do
      width[i] = math.max(width[i], #row[i])
    end
  end
  local function fmt(row)
    local cells = {}
    for i = 1, 4 do
      cells[i] = row[i] .. (" "):rep(width[i] - #row[i])
    end
    cells[5] = row[5]
    return table.concat(cells, "  ")
  end

  local nmod = vim.tbl_count(modules)
  local lines = {
    "=== Patterns ===",
    "Root: " .. root,
    ("%d findings in %d modules, %d built by hand, %d under %.1f confidence (marked ?, a guess)"):format(
      #rows,
      nmod,
      own,
      low,
      M.LOW
    ),
    "",
    fmt(head),
  }
  for _, row in ipairs(body) do
    lines[#lines + 1] = fmt(row)
  end
  return lines
end

---Scan without blocking and show the table in a scratch view.
---@param opts? { root?: string, cmd?: string[] }
function M.run(opts)
  opts = opts or {}
  local notify = require("insights.util.notify").create("[insights.patterns]")
  local root = require("insights.metrics").normalize_dir(
    (opts.root and opts.root ~= "" and opts.root) or vim.fn.getcwd()
  )
  if vim.fn.isdirectory(root) == 0 then
    notify.warn("not a directory: " .. root)
    return
  end
  notify.info("scanning for patterns in " .. root .. " ...")
  local asked = { win = vim.api.nvim_get_current_win(), buf = vim.api.nvim_get_current_buf() }
  M.scan_async(root, function(rows, err)
    if not rows then
      notify.error(err or "scan failed")
      return
    end
    if #rows == 0 then
      notify.info("no patterns found")
      return
    end
    local here = require("insights.metrics").normalize_dir(vim.fn.getcwd())
    local lines = M.format_lines(rows, root, root ~= here)
    require("insights.ui.scratch").open(
      lines,
      "Patterns — " .. vim.fn.fnamemodify(root, ":t"),
      { asked = asked }
    )
  end, { cmd = opts.cmd })
end

return M
