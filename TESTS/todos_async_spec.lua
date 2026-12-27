-- TESTS/todos_async_spec.lua — `:Insights todos` does not wait for rg, and only
-- the newest scan reports.
--
-- **No rg process is started.** `vim.system` is replaced by a fake that keeps
-- every exit callback until the spec answers it, so what is counted is calls
-- (processes started, processes killed, reports made), not time.

return function(H)
  local config = require("insights.config")

  local replaced_modules = { "lib.nvim.ui.list", "insights.todos" }
  local saved = {}
  for _, name in ipairs(replaced_modules) do
    saved[name] = package.loaded[name]
  end
  local real_system = vim.system
  local real_executable = vim.fn.executable
  local saved_env = vim.env.INSIGHTS_AUDIT

  local reports = {}
  package.loaded["lib.nvim.ui.list"] = {
    qf = function(items, title)
      reports[#reports + 1] = { items = items, title = title }
    end,
  }
  package.loaded["insights.todos"] = nil

  local ok, err = pcall(function()
    -- The short limit only matters to a version that waits: it gives up instead of hanging the suite.
    config.setup({
      todos = { search = { ui = "qf" } },
      symbols = { indexing = { timeout_ms = 200 } },
    })
    local todos = require("insights.todos")
    todos.reset()

    local runs = {}
    vim.fn.executable = function(name)
      return name == "rg" and 1 or real_executable(name)
    end
    vim.system = function(cmd, opts, on_exit)
      local run = { cmd = cmd, opts = opts, on_exit = on_exit, kills = 0 }
      runs[#runs + 1] = run
      return {
        kill = function()
          run.kills = run.kills + 1
        end,
      }
    end

    local done = {}
    local function on_done(label)
      return function(count)
        done[#done + 1] = { label = label, count = count }
      end
    end

    local function answer(run, line)
      run.on_exit({ code = 0, signal = 0, stdout = line .. "\n", stderr = "" })
    end

    ---Let the scheduled callbacks run.
    local function drain()
      local drained = false
      vim.schedule(function()
        drained = true
      end)
      vim.wait(1000, function()
        return drained
      end)
    end

    local real_wait, waits = vim.wait, 0
    vim.wait = function(...)
      waits = waits + 1
      return real_wait(...)
    end
    local opened, open_err = pcall(todos.open, { ui = "qf" }, on_done("first"))
    vim.wait = real_wait
    H.ok(opened, tostring(open_err))
    H.eq(waits, 0, "open does not wait for rg")
    H.eq(#runs, 1, "one rg started")
    H.eq(#reports, 0, "open returns before rg is through")
    H.eq(runs[1].opts.timeout, 200, "rg runs under the configured time limit")

    todos.open({ ui = "qf", keywords = { "FIX" } }, on_done("second"))
    H.eq(#runs, 2, "the second call starts its own rg")
    H.eq(runs[1].kills, 1, "...and stops the first one")

    -- The newer scan finishes first, the older one afterwards.
    answer(runs[2], "lua/new.lua:1:4:-- FIX: newest")
    drain()
    answer(runs[1], "lua/old.lua:1:4:-- TODO: stale")
    drain()

    H.eq(#reports, 1, "one report")
    H.contains(reports[1].items[1].text, "newest", "...of the newest scan")
    H.eq(#done, 1, "a superseded scan does not call back")
    H.eq(done[1].label, "second", "the newest one does")
    H.eq(done[1].count, 1, "...with its count")

    -- A `:cd` while rg runs must not move the relative hits into the other tree.
    local root = vim.fn.getcwd()
    local elsewhere = vim.fn.tempname()
    vim.fn.mkdir(elsewhere, "p")
    todos.open({ ui = "qf" }, on_done("third"))
    vim.cmd.cd(vim.fn.fnameescape(elsewhere))
    vim.env.INSIGHTS_AUDIT = "other"
    answer(runs[3], "./lua/a.lua:1:4:-- TODO: here\n./app/$INSIGHTS_AUDIT.lua:2:4:-- TODO: route")
    drain()
    vim.cmd.cd(vim.fn.fnameescape(root))
    vim.fn.delete(elsewhere, "rf")

    H.eq(#reports, 2, "the third scan reports")
    local files = {}
    for _, item in ipairs(reports[2].items) do
      files[#files + 1] = item.filename
    end
    table.sort(files)
    local base = vim.fs.normalize(root, { expand_env = false })
    H.eq(
      table.concat(files, "\n"),
      base .. "/app/$INSIGHTS_AUDIT.lua\n" .. base .. "/lua/a.lua",
      "relative hits stay in the tree that was scanned, a `$` in a name stays part of it"
    )
  end)

  vim.system = real_system
  vim.env.INSIGHTS_AUDIT = saved_env
  vim.fn.executable = real_executable
  for _, name in ipairs(replaced_modules) do
    package.loaded[name] = saved[name]
  end
  config.setup({})
  if not ok then
    error(err, 0)
  end
end
