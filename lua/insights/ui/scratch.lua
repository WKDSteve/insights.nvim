---@module 'insights.ui.scratch'
---@brief Display content in a read-only scratch buffer.
local M = {}

local api = vim.api
local map = require("lib.nvim.bindings.keymap")
local window = require("lib.nvim.window")
local notify = require("insights.util.notify").create("[insights.ui.scratch]")
local jump = require("insights.ui.jump")

---@internal
---Can `win` host the scratch buffer? True for a normal editing window
---(buftype "") or a window already showing one of our scratch buffers — but
---never a floating window or a special sidebar (neo-tree, qf, help, terminal).
---@param win integer
---@return boolean
local function is_usable_window(win)
  local wcfg = api.nvim_win_get_config(win)
  if wcfg and wcfg.relative and wcfg.relative ~= "" then
    return false
  end -- floating
  local b = api.nvim_win_get_buf(win)
  local bt = api.nvim_get_option_value("buftype", { buf = b })
  if bt == "" then
    return true
  end
  local ok, marked = pcall(api.nvim_buf_get_var, b, "insights_scratch")
  return ok and marked == true
end

---@internal
---Find a window to display the scratch buffer in, opening a split if the
---current window is a sidebar (so we never hijack neo-tree etc.), or if
---`force_new` is set -- so we never hijack an *existing scratch buffer's own
---window* either (that buffer is typically `bufhidden = "wipe"`, and
---swapping it out from under itself would silently destroy it).
---
---With `asked` (a report that took a while) it is the window the report was
---asked from, without moving the focus; nil when that one is closed or shows
---another buffer by now, so what the user went on to is never replaced.
---@param force_new boolean|nil
---@param asked Insights.Scratch.Asked|nil
---@return integer|nil win
local function target_window(force_new, asked)
  if asked then
    if not api.nvim_win_is_valid(asked.win) or api.nvim_win_get_buf(asked.win) ~= asked.buf then
      return nil
    end
    if is_usable_window(asked.win) then
      return asked.win
    end
    if api.nvim_get_current_win() ~= asked.win then
      return nil
    end
  end
  if not force_new then
    if is_usable_window(api.nvim_get_current_win()) then
      return api.nvim_get_current_win()
    end
    for _, w in ipairs(api.nvim_list_wins()) do
      if is_usable_window(w) then
        api.nvim_set_current_win(w)
        return w
      end
    end
  end
  vim.cmd("botright split")
  return api.nvim_get_current_win()
end

-- The window the last `beside` report was opened in, and that report.
---@type { win: integer, buf: integer }|nil
local beside_last = nil

---@internal
---Show `buf` next to the window it was asked from, without taking the focus. The window of the last such report is used
---again while it still shows it. When the asking window is gone, shows another buffer, is in another tab or cannot be
---split (a float, a sidebar), the report opens at the bottom of the current tab.
---@param buf integer
---@param asked Insights.Scratch.Asked
---@return integer|nil win  nil when there is no room for one more window
local function show_beside(buf, asked)
  local tab = api.nvim_get_current_tabpage()
  local function here(win, shows)
    return api.nvim_win_is_valid(win)
      and api.nvim_win_get_tabpage(win) == tab
      and api.nvim_win_get_buf(win) == shows
  end

  local win
  if beside_last and beside_last.win ~= asked.win and here(beside_last.win, beside_last.buf) then
    win = beside_last.win
    api.nvim_win_set_buf(win, buf)
  else
    local targets = { -1 }
    if here(asked.win, asked.buf) and is_usable_window(asked.win) then
      table.insert(targets, 1, asked.win)
    end
    for _, target in ipairs(targets) do
      local ok, opened = pcall(api.nvim_open_win, buf, false, { split = "below", win = target })
      if ok and opened ~= 0 then
        win = opened
        break
      end
    end
  end
  beside_last = win and { win = win, buf = buf } or nil
  return win
end

---Where a report was asked for. Taken before a scan that does not block: the user may be in another window, or have
---opened another buffer, when it is through.
---@class Insights.Scratch.Asked
---@field win integer
---@field buf integer
---@field mode string|nil  first letter of the mode, for a picker (`insights.ui.asked`)

---Extra buffer-local keymap to install in a scratch buffer.
---@class ScratchKeymap
---@field [1] string         mode
---@field [2] string         lhs
---@field [3] string|function rhs
---@field desc string|nil

---@internal
---Read-only cheatsheet of every key bound on this scratch buffer — the
---fixed close/follow keys plus whatever the caller passed via `opts.keymaps`.
---@param title string|nil
---@param rows { lhs: string, desc: string }[]
---@return nil
local function show_help(title, rows)
  local widest = #"?"
  for _, r in ipairs(rows) do
    widest = math.max(widest, #r.lhs)
  end

  local lines = { "", (" %s keys"):format(title or "Insights"), "" }
  local function row(lhs, desc)
    lines[#lines + 1] = ("  %-" .. widest .. "s   %s"):format(lhs, desc)
  end
  for _, r in ipairs(rows) do
    row(r.lhs, r.desc)
  end
  row("?", "Show this help")
  lines[#lines + 1] = ""

  local width = 40
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end

  -- ui.nvim is optional here: the report itself never needs it, only this
  -- nicer floating cheatsheet does. Without it, fall back to the same plain
  -- scratch buffer used for the report.
  local ok_kit, kit = pcall(require, "ui.kit")
  if ok_kit then
    kit.viewer({
      lines = lines,
      title = (title or "Insights") .. " Keys",
      filetype = "insights-scratch-help",
      width = math.min(width + 2, math.floor(vim.o.columns * 0.9)),
      height = math.min(#lines, math.floor(vim.o.lines * 0.8)),
    })
    return
  end
  -- Always a fresh split here, never the reuse-current-window path: the
  -- window we would otherwise reuse is the one already showing the report
  -- this cheatsheet was requested from, and that report buffer is
  -- `bufhidden = "wipe"` -- swapping its window's buffer out wipes it with
  -- no way back. A new split leaves the report exactly where it was.
  M.open(lines, (title or "Insights") .. " Keys", { new_window = true })
end

---Open a scratch buffer containing `lines`, closing on `q` / `<Esc>`.
---@param lines string[]
---@param title string|nil
---@param opts { keymaps: ScratchKeymap[]|nil, new_window: boolean|nil, asked: Insights.Scratch.Asked|nil, beside: Insights.Scratch.Asked|nil }|nil
---   extra buffer-local keymaps; `new_window = true` forces a fresh split
---   instead of possibly reusing (and thereby destroying) the current
---   window's own scratch buffer -- see `show_help`'s fallback above;
---   `asked` puts it into that window, and keeps it as a hidden buffer that
---   is named to the user when the window went on to something else;
---   `beside` opens it next to that window instead, never with the focus.
---@return integer|nil bufnr
function M.open(lines, title, opts)
  if not lines or #lines == 0 then
    notify.warn("nothing to display")
    return
  end

  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, vim.tbl_map(jump.one_line, lines))
  api.nvim_set_option_value("modifiable", false, { buf = buf })
  api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  api.nvim_set_option_value("swapfile", false, { buf = buf })
  api.nvim_buf_set_var(buf, "insights_scratch", true)

  if title then
    pcall(api.nvim_buf_set_name, buf, "insights://" .. title)
  end

  -- Display in a normal window; never replace a sidebar's buffer (neo-tree
  -- would misread the buffer name as a path, and BufEnter-driven plugins can
  -- error on the transient buffer id).
  local win
  if opts and opts.beside then
    win = show_beside(buf, opts.beside)
  else
    win = target_window(opts and opts.new_window, opts and opts.asked)
    if win then
      api.nvim_win_set_buf(win, buf)
    end
  end
  if not win then
    api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
    api.nvim_set_option_value("buflisted", true, { buf = buf })
    notify.info(
      ("%s is ready, its window is in other use: :buffer %d"):format(title or "The report", buf)
    )
  end

  local ui_cfg = require("insights.config").get().ui or {}
  local km = { noremap = true, silent = true, buffer = buf }
  local close_keys = ui_cfg.close_keys or { "q", "<Esc>" }
  if win then
    window.nice_quit(win, { keys = close_keys })
  else
    -- shown later: from then on it is like any other report
    api.nvim_create_autocmd("BufWinEnter", {
      buffer = buf,
      once = true,
      callback = function()
        api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
        window.nice_quit(api.nvim_get_current_win(), { keys = close_keys })
      end,
    })
  end

  local help_rows = { { lhs = table.concat(close_keys, ", "), desc = "Close" } }

  if ui_cfg.follow_key and ui_cfg.follow_key ~= false then
    map("n", ui_cfg.follow_key, function()
      local line = api.nvim_get_current_line()
      local file, lnum = jump.parse(line)
      if file and lnum then
        jump.open(file, lnum)
      end
    end, km, "insights: follow path:line")
    help_rows[#help_rows + 1] = { lhs = ui_cfg.follow_key, desc = "Follow path:line under cursor" }
  end

  -- Caller-supplied buffer-local keymaps (e.g. imports' "go to definition").
  if opts and opts.keymaps then
    for _, m in ipairs(opts.keymaps) do
      map(m[1], m[2], m[3], { noremap = true, silent = true, buffer = buf }, m.desc)
      help_rows[#help_rows + 1] = { lhs = m[2], desc = m.desc or "" }
    end
  end

  map("n", "?", function()
    show_help(title, help_rows)
  end, km, "insights: show keymap cheatsheet")

  return buf
end

return M
