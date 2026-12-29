---@module 'insights.symbols.open'
--- The one place a symbol picker gets opened.
---
--- `:Insights symbols` and the two `symbols_*` keymaps both want the same
--- thing: pick a scope and a symbol type, scan, and show the result in a UI.
--- They used to do it separately, and drifted -- the keymaps hardcoded
--- cwd/functions/one UI, and had lost the "nothing found" guard and `rebuild`
--- that the command path has. Anything shared between the two lives here now,
--- so a fix lands once.
---
--- The token lists are here rather than in `bindings/usrcmds.lua` for the same
--- reason: they drive the command's `<Tab>` completion *and* the validation of
--- a keymap's configured scope/type, and two copies of "which scopes exist"
--- is exactly the kind of thing that goes stale on one side only.

local notify = require("insights.util.notify").create("[insights.symbols]")

local M = {}

---@class Insights.SymbolUi
---@field name string
---@field available fun(): boolean  Whether the picker is installed (the last backend is always available)
---@field open fun(entries: table[], title: string, asked?: Insights.Scratch.Asked, command?: string)  `asked`: where the symbols were asked for, `command`: what opens the list again

---The pickers, best first. `default_ui` is the first available one, `M.UIS` and
---the `:Insights symbols` completion list their names; a new picker is one
---`M.register_ui` call.
---@type Insights.SymbolUi[]
local UI_BACKENDS = {
  {
    name = "telescope",
    available = function()
      return pcall(require, "telescope")
    end,
    open = function(entries, title, asked, command)
      if require("insights.ui.asked").still_there(asked, title, command) then
        require("insights.ui.pick").open("telescope", entries, title)
      end
    end,
  },
  {
    name = "fzf",
    available = function()
      return pcall(require, "fzf-lua")
    end,
    open = function(entries, title, asked, command)
      if require("insights.ui.asked").still_there(asked, title, command) then
        require("insights.ui.pick").open("fzf", entries, title)
      end
    end,
  },
  {
    name = "scratch",
    available = function()
      return true
    end,
    open = function(entries, title, asked)
      local lines = {}
      for _, e in ipairs(entries) do
        lines[#lines + 1] = string.format(
          "%s:%d  [%s] %s",
          e.filename or "?",
          e.lnum or 0,
          e.func_type or "?",
          e.name or "?"
        )
      end
      require("insights.ui.scratch").open(lines, title, { asked = asked })
    end,
  },
}

---Whether `symbols.enable` lets the `:Insights` commands and the `symbols_*`
---keymaps run; warns when it does not. `M.open` itself does not ask: the Lua
---API is not switched off by that key.
---@return boolean
function M.allowed()
  local cfg = require("insights.config").get()
  if cfg.symbols and cfg.symbols.enable then
    return true
  end
  require("insights.util.notify")
    .create("[insights]")
    .warn("symbols feature is disabled (set symbols.enable = true in setup)")
  return false
end

---@type string[]
M.SCOPES = { "cwd", "buffer" }

---How each symbol type is scanned: the notice shown first, then the scan.
---`scan` answers through `done`, on the main loop; the function scan runs rg
---without blocking the editor, the Tree-sitter ones answer right away.
---@type table<string, { notice: string, scan: fun(symbols: table, scope: string, rebuild: boolean, done: fun(entries: table[]|nil, msg: string|nil)) }>
local SCANNERS = {
  functions = {
    notice = "scanning symbols…",
    scan = function(symbols, scope, rebuild, done)
      symbols.get_async(scope, rebuild, done)
    end,
  },
  tables = {
    notice = "scanning Lua tables…",
    scan = function(symbols, scope, _, done)
      done(symbols.get_tables(scope))
    end,
  },
  strings = {
    notice = "scanning Lua strings…",
    scan = function(symbols, scope, _, done)
      done(symbols.get_strings(scope))
    end,
  },
}

---@type string[]
M.TYPES = { "functions", "tables", "strings" }

---@type string[]
M.UIS = {}
for i, b in ipairs(UI_BACKENDS) do
  M.UIS[i] = b.name
end

---Add (or replace, by name) a picker backend. It is reachable through
---`ui = "<name>"`, and becomes the default only when neither telescope nor fzf
---is installed (`scratch` stays the last resort).
---@param backend Insights.SymbolUi
function M.register_ui(backend)
  vim.validate("name", backend.name, "string")
  vim.validate("available", backend.available, "function")
  vim.validate("open", backend.open, "function")
  for i, b in ipairs(UI_BACKENDS) do
    if b.name == backend.name then
      UI_BACKENDS[i] = backend
      return
    end
  end
  UI_BACKENDS[#UI_BACKENDS + 1] = backend
  M.UIS[#M.UIS + 1] = backend.name
end

---`order` with the engine set in pickers.nvim in front, when this plugin has a list for it
---(`lib.nvim.pick.auto`; a lib.nvim without it keeps the order of this plugin).
---@param order string[]
---@return string[]
local function auto_order(order)
  local has_pick, pick = pcall(require, "lib.nvim.pick")
  if has_pick and type(pick.auto) == "function" then
    return pick.auto(order, { listed = true })
  end
  return order
end

---Whichever picker is actually installed: the engine set in pickers.nvim first, else best first.
---@return string
function M.default_ui()
  for _, engine in ipairs(auto_order({ "telescope", "fzf-lua" })) do
    local name = engine == "fzf-lua" and "fzf" or engine
    for _, b in ipairs(UI_BACKENDS) do
      if b.name == name and b.available() then
        return name
      end
    end
  end
  for _, b in ipairs(UI_BACKENDS) do
    if b.name ~= "scratch" and b.available() then
      return b.name
    end
  end
  return "scratch"
end

---The picker to open for the requested `ui`: the default one when none is asked for, and, when the asked-for
---picker is not installed, the default one too, said once. Decided before the scan so a key bound to a picker
---that is missing does not index the whole project for nothing. An unknown name stays as it is (`open_picker`).
---@param ui string|nil
---@return string
function M.usable_ui(ui)
  if ui == nil then
    return M.default_ui()
  end
  for _, b in ipairs(UI_BACKENDS) do
    if b.name == ui and not b.available() then
      local fallback = M.default_ui()
      notify.warn(("%s is not installed, using %s"):format(ui, fallback))
      return fallback
    end
  end
  return ui
end

---@internal
---@param entries table[]
---@param ui string
---@param label string
---@param asked Insights.Scratch.Asked
local function open_picker(entries, ui, label, asked)
  local title = string.format("Symbols (%s) — %d found", label, #entries)
  local backend
  for _, b in ipairs(UI_BACKENDS) do
    if b.name == ui then
      backend = b
    end
  end
  -- An unknown name falls back to telescope, as it always has.
  backend = backend or UI_BACKENDS[1]
  local command = ("Insights symbols %s %s"):format(label, backend.name)
  backend.open(entries, title, asked, command)
end

---Scan for symbols and show them. The picker opens once the scan is through;
---the editor takes input meanwhile.
---
--- Every field is optional; a missing scope is "cwd" and a missing type
--- "functions". `symbols.default_scope` is not read here: the command resolves
--- it before the call, the keymaps keep their own "cwd".
---@param opts { scope?: string, type?: string, ui?: string, rebuild?: boolean }|nil
function M.open(opts)
  opts = opts or {}

  local scope = opts.scope or "cwd"
  local sym_type = opts.type or "functions"
  local ui = M.usable_ui(opts.ui)

  local symbols = require("insights.symbols")
  -- An unknown type scans functions, as it always has.
  local scanner = SCANNERS[sym_type] or SCANNERS.functions
  notify.info(scanner.notice)
  local asked = require("insights.ui.asked").here()
  scanner.scan(symbols, scope, opts.rebuild == true, function(entries, msg)
    if msg then
      notify.info(msg)
    end

    if not entries or #entries == 0 then
      notify.warn("nothing found")
      return
    end

    open_picker(entries, ui, scope .. " " .. sym_type, asked)
  end)
end

---Normalize a `keymaps.symbols_*` config value.
---
--- Accepts the historical plain-string form (`"<leader>ps"`, meaning cwd +
--- functions) and the table form that can also name a scope, a type, and
--- `rebuild`. Returns nil when the mapping is disabled.
---
--- An unknown scope or type is reported and then *ignored*, falling back to
--- the default rather than passing a typo down to a scanner that would answer
--- with a confusing "nothing found".
---@param value string|false|table|nil
---@param key string  # config key name, for the error message
---@return { lhs: string, scope?: string, type?: string, rebuild?: boolean }|nil
function M.normalize_keymap(value, key)
  if value == nil or value == false or value == "" then
    return nil
  end

  if type(value) == "string" then
    return { lhs = value }
  end

  if type(value) ~= "table" or type(value.lhs) ~= "string" or value.lhs == "" then
    notify.warn(("keymaps.%s: expected a string or a table with an `lhs` string"):format(key))
    return nil
  end

  local spec = { lhs = value.lhs, rebuild = value.rebuild == true }

  if value.scope ~= nil then
    if vim.tbl_contains(M.SCOPES, value.scope) then
      spec.scope = value.scope
    else
      notify.warn(
        ("keymaps.%s: unknown scope %s, using %q"):format(
          key,
          vim.inspect(value.scope),
          M.SCOPES[1]
        )
      )
    end
  end

  if value.type ~= nil then
    if vim.tbl_contains(M.TYPES, value.type) then
      spec.type = value.type
    else
      notify.warn(
        ("keymaps.%s: unknown type %s, using %q"):format(key, vim.inspect(value.type), M.TYPES[1])
      )
    end
  end

  return spec
end

return M
