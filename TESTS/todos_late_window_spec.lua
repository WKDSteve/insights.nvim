-- TESTS/todos_late_window_spec.lua -- where the report of `:Insights todos` opens when its scan ends: the quickfix list
-- and the scratch report without the focus, whatever the user did meanwhile, a picker only for a user who stayed.

return function(H)
  local api = vim.api
  local config = require("insights.config")
  local todos = require("insights.todos")
  config.setup({})

  local names = { "telescope", "fzf-lua", "snacks", "insights.ui.telescope", "insights.ui.fzf" }
  local real = { notify = vim.notify, scan = todos.scan_async, mode = api.nvim_get_mode }
  local loaded = {}
  for _, name in ipairs(names) do
    loaded[name] = package.loaded[name] or false
  end

  local opened, said, answer = {}, {}, nil
  package.loaded["telescope"], package.loaded["fzf-lua"] = {}, {}
  for _, ui in ipairs({ "telescope", "fzf" }) do
    package.loaded["insights.ui." .. ui] = {
      open = function()
        opened[#opened + 1] = { ui = ui, win = api.nvim_get_current_win() }
      end,
    }
  end
  package.loaded["snacks"] = {
    picker = {
      pick = function()
        opened[#opened + 1] = { ui = "snacks", win = api.nvim_get_current_win() }
      end,
    },
  }

  ---Ask for a report in a fresh single window; `answer()` ends its scan.
  ---@return integer win  the window it was asked from
  local function ask(ui)
    opened, said, answer = {}, {}, nil
    todos.open({ ui = ui, keywords = { "FIX" } })
    H.ok(answer, ui .. ": the scan runs")
    return api.nvim_get_current_win()
  end

  local function fresh()
    vim.cmd("silent! cclose | silent! only | enew")
  end

  ---The window of the current tab that shows a report, if any.
  local function report_win(ui)
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      local buf = api.nvim_win_get_buf(win)
      if
        (ui == "qf" and vim.bo[buf].buftype == "quickfix")
        or (ui == "scratch" and vim.b[buf].insights_scratch)
      then
        return win
      end
    end
  end

  local ok, err = pcall(function()
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    -- the scan, answered when the case says so
    todos.scan_async = function(_, cb)
      answer = function()
        cb({ { filename = "a.lua", lnum = 1, col = 1, keyword = "FIX", text = "-- FIX: x" } }, nil)
      end
      return { kill = function() end }
    end

    for _, ui in ipairs({ "qf", "scratch" }) do
      fresh()
      local win = ask(ui)
      local buf = api.nvim_win_get_buf(win)
      answer()
      H.ok(report_win(ui), ui .. ": the report opens")
      H.eq(api.nvim_get_current_win(), win, ui .. ": without the focus")
      H.eq(api.nvim_win_get_buf(win), buf, ui .. ": and the asking window keeps its buffer")

      fresh()
      ask(ui)
      vim.cmd("new")
      local other = api.nvim_get_current_win()
      answer()
      H.ok(report_win(ui), ui .. ": it opens for a user in another window")
      H.eq(api.nvim_get_current_win(), other, ui .. ": who keeps the focus")

      fresh()
      win = ask(ui)
      vim.cmd("new")
      other = api.nvim_get_current_win()
      api.nvim_win_close(win, true)
      answer()
      H.ok(report_win(ui), ui .. ": it opens when the asking window is gone")
      H.eq(api.nvim_get_current_win(), other, ui .. ": again without the focus")

      fresh()
      win = ask(ui)
      local another = api.nvim_create_buf(true, false)
      api.nvim_win_set_buf(win, another)
      answer()
      H.ok(report_win(ui), ui .. ": it opens when the asking window shows another buffer")
      H.eq(api.nvim_win_get_buf(win), another, ui .. ": which stays")
      H.eq(api.nvim_get_current_win(), win, ui .. ": and keeps the focus")
    end

    -- the scratch report is next to the window that asked, and one window is enough for all of them
    fresh()
    local asking = ask("scratch")
    vim.cmd("botright vnew")
    answer()
    local first = report_win("scratch")
    H.eq(api.nvim_win_get_position(first)[2], 0, "scratch: in the column of the asking window")
    api.nvim_set_current_win(asking)
    local count = #api.nvim_tabpage_list_wins(0)
    ask("scratch")
    answer()
    H.eq(#api.nvim_tabpage_list_wins(0), count, "scratch: the next report opens no third window")
    H.eq(report_win("scratch"), first, "scratch: it takes the window of the last one")

    for _, ui in ipairs({ "snacks", "telescope", "fzf" }) do
      fresh()
      ask(ui)
      answer()
      H.eq(#opened, 1, ui .. ": opens for the user who stayed")
      H.eq(opened[1].ui, ui, ui .. ": the one asked for")

      fresh()
      ask(ui)
      vim.cmd("new")
      local other = api.nvim_get_current_win()
      answer()
      H.eq(#opened, 0, ui .. ": does not open over another window")
      H.eq(api.nvim_get_current_win(), other, ui .. ": and leaves the focus")
      H.contains(said[#said], "`:Insights todos FIX " .. ui .. "`", ui .. ": says how to open it")

      fresh()
      ask(ui)
      api.nvim_win_set_buf(0, api.nvim_create_buf(true, false))
      answer()
      H.eq(#opened, 0, ui .. ": nor over another buffer in the same window")

      for _, earlier in ipairs({ "qf", "scratch" }) do
        fresh()
        ask(earlier)
        answer()
        local win = ask(ui)
        api.nvim_set_current_win(report_win(earlier))
        answer()
        H.eq(#opened, 1, ("%s: the earlier %s report is not moving on"):format(ui, earlier))
        H.eq(opened[1].win, win, ui .. ": it opens over the window that asked")
      end

      -- a report of the plugin (imports, symbols, patterns) opens in the window that asked, over its buffer
      fresh()
      local asking_win = ask(ui)
      local place = { win = asking_win, buf = api.nvim_win_get_buf(asking_win) }
      require("insights.ui.scratch").open({ "a.lua:1  x" }, "Imports", { asked = place })
      H.ok(api.nvim_win_get_buf(asking_win) ~= place.buf, ui .. ": the report took the window")
      answer()
      H.eq(#opened, 1, ui .. ": a report in the asking window is not moving on")
      H.eq(opened[1].win, asking_win, ui .. ": it opens over that window")

      -- the picker would take what is typed
      fresh()
      ask(ui)
      api.nvim_get_mode = function()
        return { mode = "i", blocking = false }
      end
      answer()
      api.nvim_get_mode = real.mode
      H.eq(#opened, 0, ui .. ": does not open for a user who started typing")
      H.contains(said[#said], "`:Insights todos FIX " .. ui .. "`", ui .. ": and says so")

      -- someone else's quickfix list is another window
      fresh()
      ask(ui)
      vim.fn.setqflist({}, " ", { title = "grep", items = { { text = "x" } } })
      vim.cmd("copen")
      answer()
      H.eq(#opened, 0, ui .. ": a quickfix list of someone else is moving on")
    end
  end)

  vim.notify, todos.scan_async, api.nvim_get_mode = real.notify, real.scan, real.mode
  for name, mod in pairs(loaded) do
    package.loaded[name] = mod or nil
  end
  vim.fn.setqflist({}, "f")
  vim.cmd("silent! cclose | silent! only | silent! %bwipeout!")
  config.setup({})
  if not ok then
    error(err, 0)
  end
end
