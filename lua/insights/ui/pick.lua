---@module 'insights.ui.pick'
---@brief The telescope and the fzf-lua list of the symbols, the imports and the annotation comments.
---
---Both are one list of `lib.nvim.pick` that names its engine: the preview and the engine's own keys for a split, a tab
---and the quickfix list come from there, with or without pickers.nvim.
local M = {}

local notify = require("insights.util.notify").create("[insights.ui.pick]")
local jump = require("insights.ui.jump")

---@class Insights.PickEntry
---@field filename? string
---@field lnum? integer
---@field col? integer
---@field name? string
---@field func_type? string

---@type table<string, Lib.Pick.Engine>
local ENGINES = { telescope = "telescope", fzf = "fzf-lua" }

---Open the list of `ui` over `entries`. When its engine cannot open one, nothing opens and the user is told why.
---@param ui "telescope"|"fzf"
---@param entries Insights.PickEntry[]
---@param title string|nil
function M.open(ui, entries, title)
  -- the fzf-lua window stays while another window is entered; telescope is gone by then
  local open = ui == "fzf" and jump.from_here() or jump.open
  local handle, why = require("lib.nvim.pick").list({
    engine = ENGINES[ui],
    title = title or "Project Symbols",
    items = entries,
    format = function(e)
      return ("%s:%d  [%s] %s"):format(
        e.filename or "?",
        e.lnum or 0,
        e.func_type or "?",
        jump.one_line(e.name or "?")
      )
    end,
    -- fzf matches what it shows; telescope the name first
    text = function(e)
      return (e.name or "") .. " " .. (e.filename or "")
    end,
    location = function(e)
      return e.filename and { file = e.filename, lnum = e.lnum, col = e.col } or nil
    end,
    on_select = function(e)
      if e.filename and e.lnum then
        open(e.filename, e.lnum)
      end
    end,
  })
  if not handle then
    notify.error("the list did not open: " .. tostring(why))
  end
end

return M
