---@module 'insights.symbols.lua_scanner'
---@brief What the three Tree-sitter scanners of Lua (functions, tables, strings) have in common.
---@description
--- A scanner differs from the others in what it collects from a parsed tree and in one word of what it says. The
--- rest is here once: which buffers are scanned, how a parser that fails is reported, which files of the cwd are read
--- and the messages about them.

local M = {}

local globbable = require("lib.nvim.fs.globbable")
local walker = require("lib.nvim.fs.collect_recursive")
local file_source = require("insights.symbols.source")
local api = vim.api
local ts = vim.treesitter

---Folders of the cwd that are not scanned.
local IGNORE = { "/%.git/", "/node_modules/", "/%.cache/", "/build/", "/dist/", "/target/" }

---One symbol a scanner found. The scanners see a buffer, not a path, so
---`filename` is stamped afterwards by whoever knows which file it was --
---`symbols/init.lua` and `scan_cwd` below.
---@class Insights.Symbols.Match
---@field name string Declared name, dotted for `M.foo`.
---@field lnum integer 1-based line of the definition.
---@field col integer 0-based column.
---@field filename string? Path of the file it was found in, stamped after the scan.
---@field func_type string? Which shape the definition had; the string and table scanners set it, the function scanner does not (the picker shows "?" for those).

---@class Insights.Symbols.LuaScannerSpec
---@field notify table  the notifier of the scanner's module (its prefix names the scanner)
---@field scanning string  how "scanning <n> Lua files ..." ends: `with Tree-sitter`, `for tables`
---@field collect fun(root: TSNode, source: integer|string): Insights.Symbols.Match[], string|nil  the matches below `root`, in any order; an error when it could not look

---@class Insights.Symbols.LuaScanner : Insights.Symbols.Scanner
---@field scan_buffer fun(bufnr: integer): Insights.Symbols.Match[], string|nil
---@field scan_text fun(text: string): Insights.Symbols.Match[], string|nil
---@field scan_cwd fun(): Insights.Symbols.Match[]

---The Lua files below the cwd, without the ignored folders.
---@return string[]
local function lua_files()
  local root = globbable(vim.fn.getcwd())
  -- lib walker, not globpath "**": 881 ms -> 63 ms on lib.nvim (2026-11-17)
  local files = walker.files_with_ext(root, { "lua" })

  local filtered = {}
  for _, f in ipairs(files) do
    -- Matched against a forward-slash copy, never `f` itself: `globpath`
    -- returns native separators, and every pattern above is hardcoded to
    -- `/` -- unnormalized, this ignore list silently matched nothing at all
    -- on Windows, the same shape of bug `tree/init.lua`'s exclusion globs
    -- had (fixed there by escaping for a `\`-based regex instead) and which
    -- `metrics.analyzer.list_files` already normalizes for before its own
    -- ignore check. From the root on: a project that itself lies below a
    -- `build` or `target` folder is not one to ignore.
    local probe = f:sub(#root + 1):gsub("\\", "/")
    local ok = true
    for _, pat in ipairs(IGNORE) do
      if probe:match(pat) then
        ok = false
        break
      end
    end
    if ok then
      filtered[#filtered + 1] = f
    end
  end
  return filtered
end

---A scanner that collects with `spec.collect`.
---@param spec Insights.Symbols.LuaScannerSpec
---@return Insights.Symbols.LuaScanner
function M.new(spec)
  local notify = spec.notify
  ---@type Insights.Symbols.LuaScanner
  local S = {}

  ---The matches of one parsed Lua source, sorted by name; the work of `scan_buffer` and `scan_text`.
  ---@param ok_p boolean     whether making the parser succeeded
  ---@param parser_obj any   the parser, or the error
  ---@param source integer|string the buffer, or the text the parser was made from (`get_node_text` reads it)
  ---@return Insights.Symbols.Match[]
  ---@return string|nil err
  local function scan_parsed(ok_p, parser_obj, source)
    if not ok_p or not parser_obj then
      local reason = (not ok_p) and tostring(parser_obj) or "no parser for this source"
      return {}, "could not get Lua Tree-sitter parser: " .. reason
    end

    local ok_t, trees = pcall(parser_obj.parse, parser_obj)
    if not ok_t or not trees or #trees == 0 then
      local reason = (not ok_t) and tostring(trees) or "no syntax tree produced"
      return {}, "Tree-sitter parse failed: " .. reason
    end

    local result, err = spec.collect(trees[1]:root(), source)
    if err then
      return {}, err
    end
    table.sort(result, function(a, b)
      return a.name < b.name
    end)
    return result, nil
  end

  ---Scan one buffer.
  ---
  ---An unscannable buffer (invalid, deleted, or not filetype=lua) legitimately
  ---has no matches -- `err` stays nil. A Tree-sitter failure on an otherwise
  ---scannable Lua buffer (no parser installed, parse raised, or a query that
  ---names a node this grammar build does not have) is a different thing: it
  ---also has zero matches, but it did not determine that there are none, so
  ---`err` is set (ERR-11) instead of answering the same bare `{}` a buffer with
  ---genuinely nothing to find would.
  ---@param bufnr integer
  ---@return Insights.Symbols.Match[]
  ---@return string|nil err
  function S.scan_buffer(bufnr)
    if not api.nvim_buf_is_valid(bufnr) then
      return {}
    end

    local ok_ft, ft = pcall(api.nvim_get_option_value, "filetype", { buf = bufnr })
    if not ok_ft or ft ~= "lua" then
      return {}
    end

    local ok_p, parser_obj = pcall(ts.get_parser, bufnr, "lua")
    return scan_parsed(ok_p, parser_obj, bufnr)
  end

  ---The same for the text of a Lua file, parsed as a string: no buffer is made, so no FileType autocmds run
  ---(ftplugins, an LSP client) and nothing stays loaded (`insights.symbols.source`).
  ---@param text string
  ---@return Insights.Symbols.Match[]
  ---@return string|nil err
  function S.scan_text(text)
    local ok_p, parser_obj = pcall(ts.get_string_parser, text, "lua")
    return scan_parsed(ok_p, parser_obj, text)
  end

  ---Scan all .lua files in the cwd. Returns a flat list of entries with `.filename` set.
  ---@return Insights.Symbols.Match[]
  function S.scan_cwd()
    local files = lua_files()
    if #files == 0 then
      notify.warn("no Lua files found in cwd")
      return {}
    end

    notify.info(string.format("scanning %d Lua files %s…", #files, spec.scanning))

    local all = {}
    local errors = {}
    -- a loaded file from its buffer, every other one as text: no bufload (insights.symbols.source)
    local loaded = file_source.loaded_buffers()
    for _, path in ipairs(files) do
      local matches, err = file_source.scan(path, loaded, S)
      if err then
        errors[#errors + 1] = err
      end
      for _, m in ipairs(matches) do
        m.filename = path
        all[#all + 1] = m
      end
    end

    -- One aggregate warning, not one per file: a missing/broken parser fails
    -- identically on every file, and notifying that once with a count (ERR-11:
    -- so the cause stays visible instead of just showing up as a short
    -- list) says the same thing as flooding the message history would.
    if #errors > 0 then
      notify.warn(
        string.format(
          "%d/%d file(s) could not be Tree-sitter scanned (%s)",
          #errors,
          #files,
          errors[1]
        )
      )
    end

    return all
  end

  return S
end

return M
