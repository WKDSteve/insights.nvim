-- TESTS/late_report_window_spec.lua — a report that is scanned for without blocking opens in the window
-- it was asked from. The user may have gone on to another window, or to another buffer, in the meantime:
-- what they look at is not replaced, and the report is not lost.

return function(H)
  local api = vim.api
  local imports = require("insights.imports")
  local patterns = require("insights.patterns")
  local symbols = require("insights.symbols")

  local dir, cleanup = H.fixture("late-report")
  local cwd = vim.fn.getcwd()
  local real = {
    executable = vim.fn.executable,
    notify = vim.notify,
    imports = imports.scan_cwd_async,
    patterns = patterns.scan_async,
    symbols = symbols.get_async,
    scratch = package.loaded["insights.ui.scratch"],
  }
  package.loaded["insights.ui.scratch"] = nil
  local answer, notes = nil, {}

  local ok, err = pcall(function()
    vim.fn.mkdir(dir .. "/lua/proj", "p")
    vim.fn.writefile(
      { 'local dead = require("vendor.thing")', "return 1" },
      dir .. "/lua/proj/a.lua"
    )
    vim.fn.executable = function()
      return 0
    end
    vim.fn.chdir(dir)
    require("insights.config").setup({ imports = { output_file = "" } })
    local data = imports.scan_cwd()
    vim.notify = function(msg)
      notes[#notes + 1] = tostring(msg)
    end
    -- the scans, answered when the case says so
    imports.scan_cwd_async = function(cb)
      answer = function()
        cb(data)
      end
    end
    patterns.scan_async = function(_, cb)
      answer = function()
        cb({
          {
            module = "m",
            pattern = "registry",
            file = "lua/m.lua",
            line = 4,
            confidence = 0.9,
            uses_lib = false,
            low = false,
          },
        })
      end
    end
    symbols.get_async = function(_, _, done)
      answer = function()
        done({ { filename = "a.lua", lnum = 1, func_type = "local", name = "go" } })
      end
    end

    local reports = {
      imports = function()
        imports.run()
      end,
      ["imports reverse"] = function()
        require("insights.imports.index").forget()
        imports.run_reverse("vendor.thing")
      end,
      ["imports unused"] = function()
        imports.run_unused()
      end,
      patterns = function()
        patterns.run({ root = dir })
      end,
      symbols = function()
        require("insights.symbols.open").open({ ui = "scratch" })
      end,
    }

    ---@param lines string[]
    local function file_buf(lines)
      local buf = api.nvim_create_buf(true, false)
      api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      return buf
    end
    local function is_report(buf)
      return vim.b[buf].insights_scratch == true
    end
    ---The report that is in no window, and that it was named to the user.
    local function waiting(what)
      local found
      for _, buf in ipairs(api.nvim_list_bufs()) do
        if is_report(buf) and #vim.fn.win_findbuf(buf) == 0 then
          found = buf
        end
      end
      H.ok(found, what .. ": the report is kept")
      H.contains(
        table.concat(notes, "\n"),
        ":buffer " .. tostring(found),
        what .. ": and named to the user"
      )
      return found
    end

    for name, ask in pairs(reports) do
      local asked_win, asked_buf, other_win, other_buf
      local function ask_and_leave()
        vim.cmd("silent! only")
        asked_win, asked_buf = api.nvim_get_current_win(), file_buf({ "asked" })
        api.nvim_win_set_buf(asked_win, asked_buf)
        answer, notes = nil, {}
        ask()
        H.ok(answer, name .. ": the scan runs")
        vim.cmd("split")
        other_win, other_buf = api.nvim_get_current_win(), file_buf({ "a", "b", "c" })
        api.nvim_win_set_buf(other_win, other_buf)
        api.nvim_win_set_cursor(other_win, { 2, 0 })
      end
      local function undisturbed(what)
        H.eq(api.nvim_get_current_win(), other_win, what .. ": the focus stays")
        H.eq(
          api.nvim_win_get_buf(other_win),
          other_buf,
          what .. ": the visited window keeps its buffer"
        )
        H.eq(api.nvim_win_get_cursor(other_win)[1], 2, what .. ": and its cursor")
      end

      ask_and_leave()
      answer()
      vim.wait(2000, function()
        return is_report(api.nvim_win_get_buf(asked_win)) or is_report(api.nvim_get_current_buf())
      end, 5)
      H.ok(
        is_report(api.nvim_win_get_buf(asked_win)),
        name .. ": the report is where it was asked for"
      )
      undisturbed(name)

      ask_and_leave()
      api.nvim_win_close(asked_win, true)
      answer()
      undisturbed(name .. ", window closed")
      local kept = waiting(name .. ", window closed")
      vim.cmd("buffer " .. kept)
      H.eq(vim.bo[kept].bufhidden, "wipe", name .. ": once shown it is a report like any other")
      H.ok(vim.fn.maparg("q", "n") ~= "", name .. ": with the key that closes it")
      vim.cmd("enew")
      H.eq(api.nvim_buf_is_valid(kept), false, name .. ": and gone when it is left")

      ask_and_leave()
      local later = file_buf({ "opened later" })
      api.nvim_win_set_buf(asked_win, later)
      answer()
      H.eq(api.nvim_win_get_buf(asked_win), later, name .. ": what the window shows by now stays")
      undisturbed(name .. ", other buffer")
      api.nvim_buf_delete(waiting(name .. ", other buffer"), { force = true })

      -- the user who stayed gets it as before
      vim.cmd("silent! only")
      asked_win = api.nvim_get_current_win()
      api.nvim_win_set_buf(asked_win, file_buf({ "asked" }))
      ask()
      answer()
      H.eq(api.nvim_get_current_win(), asked_win, name .. ": stayed, same window")
      H.ok(is_report(api.nvim_get_current_buf()), name .. ": stayed, the report is there")
    end
  end)

  vim.fn.executable, vim.notify = real.executable, real.notify
  imports.scan_cwd_async, patterns.scan_async, symbols.get_async =
    real.imports, real.patterns, real.symbols
  package.loaded["insights.ui.scratch"] = real.scratch
  vim.cmd("silent! only")
  vim.cmd("silent! %bwipeout!")
  vim.fn.chdir(cwd)
  require("insights.config").setup({})
  cleanup()
  if not ok then
    error(err, 0)
  end
end
