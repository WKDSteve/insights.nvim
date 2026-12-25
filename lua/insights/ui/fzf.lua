---@module 'insights.ui.fzf'
---@brief fzf-lua picker for symbol index.
local M = {}

local notify = require("insights.util.notify").create("[insights.ui.fzf]")
local jump = require("insights.ui.jump")

---Open a fzf-lua picker over symbol entries.
---@param entries table[]
---@param title   string
function M.open(entries, title)
  local ok, fzf = pcall(require, "fzf-lua")
  if not ok then
    notify.error("fzf-lua is not installed")
    return
  end

  local lines = {}
  for _, e in ipairs(entries) do
    lines[#lines + 1] = string.format(
      "%s:%d  [%s] %s",
      e.filename or "?",
      e.lnum or 0,
      e.func_type or "?",
      jump.one_line(e.name or "?")
    )
  end

  local open = jump.from_here()
  fzf.fzf_exec(lines, {
    prompt = (title or "Project Symbols") .. "> ",
    previewer = "builtin",
    actions = {
      ["default"] = function(sel)
        -- Nothing matched the prompt: nothing is selected.
        local file, lnum = jump.parse(sel and sel[1] or "")
        if file and lnum then
          open(file, lnum)
        end
      end,
    },
    winopts = { preview = { default = "builtin" } },
  })
end

return M
