---@module 'insights.cli'
---@brief The commands of `scripts/insights.lua`: the static analyses without a running editor, for CI and hooks.
---@description
---     nvim --headless -u NONE -l scripts/insights.lua <scan|imports|smells|todos|metrics|unimported|patterns> [options]
---
--- Each command runs the same function the editor's `:Insights` route runs and prints its result: one line per hit
--- (`file:line: text`, paths relative to the root) or, with `--format=json`, one document
--- `{ schema, command, root, count, items }` (`metrics`: `{ schema, command, root, report }`). Nothing opens a window.
---
--- The configuration is the plugin's defaults: options given to `setup()` in the editor config are not seen.
---
--- Exit codes: 0 done, 1 `--strict` and something was found (or an analysis failed), 2 usage, 3 the environment
--- (ripgrep missing for `scan`/`todos`).

local M = {}

M.SCHEMA = 1

local COMMANDS = {
  scan = "the symbol index (functions; Lua through Tree-sitter when the parser is there)",
  imports = "every import/require: file, line, module, language, external or not",
  smells = "magic numbers and hardcoded constants in the Lua source",
  todos = "annotation comments (TODO, FIXME, ...), case-sensitive",
  metrics = "file, line, comment and annotation statistics (Lua and documentation)",
  unimported = "components used but not imported (astro, jsx/tsx, vue, svelte files)",
  patterns = "design patterns per module with confidence, own build or lib.nvim (lib.nvim.patterns.detect)",
}

local ORDER = { "scan", "imports", "smells", "todos", "metrics", "unimported", "patterns" }

local USAGE_HEAD = [[
usage: nvim --headless -u NONE -l scripts/insights.lua <command> [options]

commands:]]

local USAGE_TAIL = [[

options:
  --root=<dir>             the project to analyze (default: the current directory)
  --format=text|json       default text
  --strict                 exit 1 when anything was found (smells, todos, unimported, imports --external)
  scan:     --rebuild      rebuild the symbol cache first
  imports:  --lang=<a,b>   only these languages (lua, python, javascript, go, rust, c)
            --external     only imports with no source file in the project
  smells:   --magic-numbers-only | --constants-only
  todos:    --keywords=<A,B>   only these keywords (default: all known)
  patterns: (no options; findings under 0.6 confidence are listed and flagged low, never left out)
  metrics:  --include-types    count `@types`/`---@meta` files too (left out by default, as in the editor)

exit: 0 done, 1 --strict and something was found (or an analysis failed), 2 usage, 3 environment (ripgrep missing)]]

---@return string
local function usage()
  local lines = { USAGE_HEAD }
  for _, name in ipairs(ORDER) do
    lines[#lines + 1] = ("  %-11s %s"):format(name, COMMANDS[name])
  end
  return table.concat(lines, "\n") .. USAGE_TAIL
end

---@class Insights.Cli.Opts
---@field command string
---@field root? string
---@field format "text"|"json"
---@field strict boolean
---@field rebuild boolean
---@field langs? string[]
---@field external boolean
---@field magic_only boolean
---@field constants_only boolean
---@field keywords? string[]
---@field include_types boolean

local FLAGS = {
  ["--strict"] = "strict",
  ["--rebuild"] = "rebuild",
  ["--external"] = "external",
  ["--magic-numbers-only"] = "magic_only",
  ["--constants-only"] = "constants_only",
  ["--include-types"] = "include_types",
}

---@param value string
---@return string[]
local function list(value)
  local out = {}
  for part in value:gmatch("[^,]+") do
    part = vim.trim(part)
    if part ~= "" then
      out[#out + 1] = part
    end
  end
  return out
end

---Parse the arguments.
---@param argv string[]
---@return Insights.Cli.Opts|nil opts
---@return string|nil err
function M.parse(argv)
  ---@type Insights.Cli.Opts
  local opts = {
    command = "",
    format = "text",
    strict = false,
    rebuild = false,
    external = false,
    magic_only = false,
    constants_only = false,
    include_types = false,
  }
  for _, a in ipairs(argv) do
    local key, value = a:match("^(%-%-[%w%-]+)=(.*)$")
    if FLAGS[a] then
      opts[FLAGS[a]] = true
    elseif key then
      if value == "" then
        return nil, ("%s needs a value"):format(key)
      end
      if key == "--root" then
        opts.root = value
      elseif key == "--format" then
        if value ~= "text" and value ~= "json" then
          return nil, "--format is text or json"
        end
        opts.format = value
      elseif key == "--lang" then
        opts.langs = list(value)
      elseif key == "--keywords" then
        opts.keywords = list(value)
      else
        return nil, ("unknown option %s"):format(key)
      end
    elseif a:sub(1, 1) == "-" then
      return nil, ("unknown option %s"):format(a)
    elseif opts.command == "" then
      opts.command = a
    else
      return nil, ("unexpected argument %s"):format(a)
    end
  end
  if opts.magic_only and opts.constants_only then
    return nil, "--magic-numbers-only and --constants-only exclude each other"
  end
  return opts, nil
end

---@param out file*
---@param text string
local function say(out, text)
  out:write(text, "\n")
end

---A path as the output shows it: relative to `root` when below it, forward slashes.
---@param root string  normalized, no trailing slash
---@param path string|nil
---@return string
local function rel(root, path)
  if not path or path == "" then
    return ""
  end
  local p = vim.fs.normalize(path, { expand_env = false })
  if p:sub(1, #root + 1):lower() == (root .. "/"):lower() then
    return p:sub(#root + 2)
  end
  return p
end

---@internal
---`root` for what opens it as a folder: `D:` alone is the current folder of that drive, `D:/` its root.
---@param root string  normalized, no trailing slash
---@return string
local function as_dir(root)
  return root:find("^%a:$") and root .. "/" or root
end

---@class Insights.Cli.Item
---@field file string
---@field line integer
---@field text string
---@field data table   the fields of the hit, as the analysis returned them (paths made relative)

---@alias Insights.Cli.Result { items?: Insights.Cli.Item[], report?: table, lines?: string[], err?: string, code?: integer }

---@param opts Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_scan(opts, root)
  if not require("insights.util.installed")("rg") then
    return { err = "ripgrep (rg) not found on PATH: the symbol index is built with it", code = 3 }
  end
  local entries, _, failure = require("insights.symbols").get("cwd", opts.rebuild)
  if failure then
    return { err = "the symbol index could not be built: " .. failure, code = 1 }
  end
  local items = {}
  for _, e in ipairs(entries or {}) do
    local file = rel(root, e.filename)
    items[#items + 1] = {
      file = file,
      line = e.lnum,
      text = ("%s%s"):format(e.name or "", e.func_type and (" [" .. e.func_type .. "]") or ""),
      data = { name = e.name, kind = e.func_type, file = file, line = e.lnum, col = e.col },
    }
  end
  return { items = items }
end

---@param opts Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_imports(opts, root)
  local imports = require("insights.imports")
  -- filtered_entries reads a token that is no language as a module prefix: an unknown --lang must not narrow to
  -- nothing in silence.
  for _, l in ipairs(opts.langs or {}) do
    if not imports.lang_id(l) then
      return { err = ("--lang: '%s' is no known language"):format(l), code = 2 }
    end
  end
  local data = imports.scan_cwd()
  local entries = imports.filtered_entries(data, opts.langs)
  local items = {}
  for _, e in ipairs(entries) do
    if not opts.external or e.external then
      local file = rel(root, e.filename)
      items[#items + 1] = {
        file = file,
        line = e.lnum,
        text = ("%s%s%s"):format(
          e.module,
          e.external and " (external)" or "",
          " [" .. e.lang .. "]"
        ),
        data = {
          module = e.module,
          name = e.name,
          field = e.field,
          file = file,
          line = e.lnum,
          lang = e.lang,
          external = e.external == true,
        },
      }
    end
  end
  return { items = items, findings = opts.external }
end

---@param opts Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_smells(opts, root)
  local smells = require("insights.smells")
  local items = {}
  if not opts.constants_only then
    for _, m in ipairs(smells.magic_numbers(root)) do
      items[#items + 1] = {
        file = m.rel,
        line = m.lnum,
        text = ("magic number %s (%s): %s"):format(m.value, m.kind, m.src),
        data = {
          smell = "magic_number",
          file = m.rel,
          line = m.lnum,
          kind = m.kind,
          value = m.value,
          src = m.src,
        },
      }
    end
  end
  if not opts.magic_only then
    for _, c in ipairs(smells.hardcoded_constants(root)) do
      local data = vim.deepcopy(c)
      data.smell = "hardcoded_constant"
      data.file = c.rel
      data.line = c.lnum
      items[#items + 1] = {
        file = c.rel,
        line = c.lnum,
        text = ("hardcoded constant %s = %s"):format(tostring(c.name), tostring(c.value)),
        data = data,
      }
    end
  end
  return { items = items }
end

---@param opts Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_todos(opts, root)
  if not require("insights.util.installed")("rg") then
    return { err = "ripgrep (rg) not found on PATH: the annotation scan uses it", code = 3 }
  end
  local entries, err =
    require("insights.todos").scan({ keywords = opts.keywords, cwd = as_dir(root) })
  if err then
    return { err = err, code = opts.keywords and 2 or 1 }
  end
  local items = {}
  for _, e in ipairs(entries) do
    local file = rel(root, e.filename)
    items[#items + 1] = {
      file = file,
      line = e.lnum,
      text = e.text,
      data = {
        keyword = e.keyword,
        word = e.word,
        file = file,
        line = e.lnum,
        col = e.col,
        text = e.text,
      },
    }
  end
  return { items = items }
end

---@param opts Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_metrics(opts, root)
  local metrics_opts = { root = root }
  -- unset: the editor's default (`metrics.exclude_type_files`, true)
  if opts.include_types then
    metrics_opts.exclude_type_files = false
  end
  local result, err = require("insights.metrics").report(metrics_opts)
  if not result then
    return { err = err, code = 1 }
  end
  return {
    lines = result.lines,
    report = { lua = result.state, misc = result.misc_state },
  }
end

--- `vim.fs.dir` that reads `$NAME` and `~` in `path` as ordinary characters (lib.nvim);
--- an older lib.nvim has no such function, then it is `vim.fs.dir` itself.
---@param path string
---@param opts? table
---@return fun(): string?, string?
local function dir_entries(path, opts)
  local ok, literal = pcall(require, "lib.nvim.fs.literal")
  if ok and type(literal) == "table" and type(literal.dir) == "function" then
    return literal.dir(path, opts)
  end
  return vim.fs.dir(path, opts)
end

---Every file below `root` whose filetype the check handles, ripgrep's file list when it is there (it honours
---.gitignore), a walk without the usual dependency folders otherwise.
---@param root string
---@return string[]
local function unimported_files(root)
  local unimported = require("insights.unimported")
  local files = {}
  local function consider(path)
    local ft = vim.filetype.match({ filename = path })
    if ft and unimported.handles_filetype(ft) then
      files[#files + 1] = path
    end
  end
  if require("insights.util.installed")("rg") then
    local argv = require("insights.util.start_argv")({
      "rg",
      "--files",
      require("insights.scan.rg").NO_CONFIG,
    })
    local res = vim.system(argv, { cwd = root, text = true }):wait()
    -- a process a signal ended is `code = 0, signal = N` with half the list: walk the tree instead
    if (res.signal or 0) == 0 and (res.code == 0 or res.code == 1) then
      for line in (res.stdout or ""):gmatch("[^\r\n]+") do
        consider(root .. "/" .. vim.fs.normalize(line, { expand_env = false }))
      end
      table.sort(files)
      return files
    end
  end
  local skip = { [".git"] = true, node_modules = true, dist = true, build = true, [".deps"] = true }
  for name, kind in
    dir_entries(root, {
      depth = 50,
      skip = function(dir)
        return not skip[vim.fs.basename(dir)]
      end,
    })
  do
    if kind == "file" then
      consider(root .. "/" .. name)
    end
  end
  table.sort(files)
  return files
end

---@param _ Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_unimported(_, root)
  local unimported = require("insights.unimported")
  local items = {}
  for _, path in ipairs(unimported_files(root)) do
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok then
      for _, name in ipairs(unimported.check_lines(lines)) do
        local file = rel(root, path)
        local lnum = 1
        for i, l in ipairs(lines) do
          -- a frontier, so <Button> is not found in <ButtonGroup>
          if l:find("<" .. name .. "%f[^%w_]") then
            lnum = i
            break
          end
        end
        items[#items + 1] = {
          file = file,
          line = lnum,
          text = ("<%s> is used but not imported"):format(name),
          data = { component = name, file = file, line = lnum },
        }
      end
    end
  end
  return { items = items }
end

---@param _ Insights.Cli.Opts
---@param root string
---@return Insights.Cli.Result
local function run_patterns(_, root)
  local patterns = require("insights.patterns")
  local rows, err = patterns.scan(root)
  if not rows then
    return { err = err, code = 3 }
  end
  local items = {}
  for _, r in ipairs(rows) do
    items[#items + 1] = {
      file = r.file,
      line = r.line,
      text = ("%s  %s  %.2f%s  %s"):format(
        r.module,
        r.pattern,
        r.confidence,
        r.low and " ?" or "",
        r.uses_lib and "lib" or "own"
      ),
      data = r,
    }
  end
  return { items = items }
end

local RUN = {
  scan = run_scan,
  imports = run_imports,
  smells = run_smells,
  todos = run_todos,
  metrics = run_metrics,
  unimported = run_unimported,
  patterns = run_patterns,
}

---Which commands report findings, so `--strict` turns a non-empty result into exit 1.
local FINDINGS = { smells = true, todos = true, unimported = true }

---Run a command line; returns the exit code.
---@param argv string[]
---@return integer code
function M.run(argv)
  local opts, err = M.parse(argv)
  if not opts then
    say(io.stderr, ("error: %s"):format(err))
    say(io.stderr, usage())
    return 2
  end
  if opts.command == "" or opts.command == "help" then
    say(opts.command == "" and io.stderr or io.stdout, usage())
    return opts.command == "" and 2 or 0
  end
  if not RUN[opts.command] then
    say(io.stderr, ("error: unknown command %s"):format(opts.command))
    say(io.stderr, usage())
    return 2
  end

  local root = vim.fs
    .normalize(vim.fn.fnamemodify(opts.root or vim.fn.getcwd(), ":p"), { expand_env = false })
    :gsub("/$", "")
  if vim.fn.isdirectory(root) == 0 then
    say(io.stderr, ("error: not a directory: %s"):format(root))
    return 2
  end
  -- The analyses read the current directory (the symbol index, the import scan), as the editor's routes do.
  local changed, why = require("lib.nvim.fs.chdir")(as_dir(root))
  if not changed then
    say(io.stderr, ("error: %s"):format(why))
    return 2
  end

  local config = require("insights.config")
  config.setup({})

  local result = RUN[opts.command](opts, root)
  if result.err then
    say(io.stderr, ("error: %s: %s"):format(opts.command, result.err))
    return result.code or 1
  end

  if opts.format == "json" then
    local doc = { schema = M.SCHEMA, command = opts.command, root = root }
    if result.report then
      doc.report = result.report
    else
      local items = {}
      for _, it in ipairs(result.items) do
        items[#items + 1] = it.data
      end
      doc.count = #items
      doc.items = items
    end
    say(io.stdout, vim.json.encode(doc))
  elseif result.lines then
    for _, l in ipairs(result.lines) do
      say(io.stdout, l)
    end
  else
    for _, it in ipairs(result.items) do
      say(io.stdout, ("%s:%d: %s"):format(it.file, it.line or 0, it.text))
    end
  end

  local found = result.items and #result.items > 0
  if opts.strict and found and (FINDINGS[opts.command] or result.findings) then
    return 1
  end
  return 0
end

M.usage = usage

return M
