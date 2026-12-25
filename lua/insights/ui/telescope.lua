---@module 'insights.ui.telescope'
---@brief Telescope picker for symbol index.
local M = {}

local notify = require("insights.util.notify").create("[insights.ui.telescope]")
local jump = require("insights.ui.jump")

---Open a telescope picker over the provided symbol entries.
---@param entries table[]   each has `.filename`, `.lnum`, `.name`, `.func_type`, `.language`
---@param title   string
function M.open(entries, title)
  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    notify.error("telescope.nvim is not installed")
    return
  end

  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local action_layout = require("telescope.actions.layout")

  pickers
    .new({}, {
      prompt_title = title or "Project Symbols",
      finder = finders.new_table({
        results = entries,
        entry_maker = function(e)
          -- Display: path:line  [type] name
          local display = string.format(
            "%s:%d  [%s] %s",
            e.filename or "?",
            e.lnum or 0,
            e.func_type or "?",
            jump.one_line(e.name or "?")
          )
          return {
            value = e,
            display = display,
            ordinal = (e.name or "") .. " " .. (e.filename or ""),
            filename = e.filename,
            lnum = e.lnum,
          }
        end,
      }),
      sorter = conf.generic_sorter({}),
      attach_mappings = function(prompt_bufnr, map)
        map("i", "<C-p>", action_layout.toggle_preview)
        map("n", "<C-p>", action_layout.toggle_preview)
        actions.select_default:replace(function()
          -- The picker's own selection, nil until its list is there: get_selected_entry() is one global for all
          -- pickers and still names the entry of the last one until then.
          local picker = action_state.get_current_picker(prompt_bufnr)
          local sel = picker and picker:get_selection()
          actions.close(prompt_bufnr)
          if sel then
            jump.open(sel.filename, sel.lnum)
          end
        end)
        return true
      end,
    })
    :find()
end

return M
