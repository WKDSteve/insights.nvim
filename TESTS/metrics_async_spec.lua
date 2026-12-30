-- TESTS/metrics_async_spec.lua -- `metrics.run` lists the files in one walk and reads them in slices: the editor gets its
-- turn in between, the report is the one the command line gets, and a stopped analysis leaves nothing behind.

return function(H)
  local metrics = require("insights.metrics")
  local config = require("insights.config")
  local walker = require("lib.nvim.fs.collect_recursive")

  local dir, cleanup = H.fixture("metrics-async")
  local other, drop_other = H.fixture("metrics-async-other")
  ---@param root string
  ---@param rel string
  ---@param lines string[]
  local function write(root, rel, lines)
    vim.fn.mkdir(vim.fs.dirname(root .. "/" .. rel), "p")
    vim.fn.writefile(lines, root .. "/" .. rel)
  end
  for i = 1, 30 do
    write(
      dir,
      ("lua/part%d/file%d.lua"):format(i % 4, i),
      { "local x = " .. i, "-- note", "", "return x" }
    )
    write(
      dir,
      ("notes/n%d.%s"):format(i, ({ "md", "txt", "json" })[i % 3 + 1]),
      { "some words " .. i }
    )
  end
  local long = {}
  for i = 1, 3000 do
    long[i] = "local v" .. i .. " = " .. i
  end
  write(dir, "lua/long.lua", long)
  write(dir, "node_modules/dep/index.lua", { "return 1" })
  write(dir, "docs/skipped.md", { "not counted" })
  write(other, "lua/only.lua", { "return 1" })

  local real_notify, real_slice = vim.notify, metrics.SLICE_MS
  local real_open = require("insights.ui.scratch").open
  local real_async, real_files = walker.files_async, walker.files
  local real_progress = package.loaded["lib.nvim.progress"]
  local out = dir .. "/out/report.md"
  local shown, said

  local function reset()
    shown, said = {}, {}
    vim.fn.mkdir(vim.fs.dirname(out), "p")
    vim.fn.writefile({ "the report before" }, out)
  end
  local function finished()
    return vim.wait(20000, function()
      return not metrics.is_running()
    end, 5)
  end
  local function all_said()
    return table.concat(said, "\n")
  end

  local ok, err = pcall(function()
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    require("insights.ui.scratch").open = function(lines, title, opts)
      shown[#shown + 1] = { lines = lines, title = title, opts = opts }
    end
    config.setup({ metrics = { output_file = out } })

    -- One walk for every extension, and what it reports is what the command line gets.
    local walks, walks_stopped = 0, 0
    walker.files_async = function(...)
      walks = walks + 1
      local stop = real_async(...)
      return function()
        walks_stopped = walks_stopped + 1
        stop()
      end
    end
    walker.files = function(...)
      walks = walks + 1
      return real_files(...)
    end
    local sync = assert(metrics.report({ root = dir }))
    H.eq(walks, 1, "report: one walk")
    H.contains(
      table.concat(sync.lines, "\n"),
      "Lua files analyzed: 31",
      "with the files that count"
    )
    walks = 0
    reset()
    metrics.run({ root = dir })
    H.ok(metrics.is_running(), "run returns while the analysis goes on")
    H.eq(#shown, 0, "before the report is there")
    H.ok(finished(), "it ends")
    H.eq(walks, 1, "run: one walk")
    H.eq(#shown, 1, "one report")
    H.eq(table.concat(shown[1].lines, "\n"), table.concat(sync.lines, "\n"), "the same report")
    H.eq(H.read(out), table.concat(sync.lines, "\n"), "also in the output file")

    -- With no time to spend it pauses at every file and within the long one, and counts what it has read.
    local updates, asked_to_stop = {}, nil
    package.loaded["lib.nvim.progress"] = {
      create = function()
        return {
          update = function(_, fields)
            updates[#updates + 1] = fields
          end,
          finish = function() end,
          cancel = function() end,
          on_cancel = function(_, fn)
            asked_to_stop = fn
          end,
        }
      end,
    }
    metrics.SLICE_MS = 0
    reset()
    metrics.run({ root = dir })
    H.ok(finished(), "it ends")
    H.eq(#shown, 1, "the report is there")
    H.eq(table.concat(shown[1].lines, "\n"), table.concat(sync.lines, "\n"), "and still the same")
    H.ok(#updates >= 61 + 5, "a turn for the editor per file and in the long one: " .. #updates)
    H.eq(updates[#updates].current, 61, "every file is counted")
    H.eq(updates[#updates].total, 61, "of all of them")

    ---Start, and wait until some files are read.
    local function under_way()
      reset()
      updates = {}
      metrics.run({ root = dir })
      H.ok(
        vim.wait(20000, function()
          return #updates > 5
        end, 1),
        "it reads"
      )
      H.ok(metrics.is_running(), "and is not through")
    end
    ---Nothing came of it, also later.
    local function nothing_left(what)
      H.falsy(metrics.is_running(), what .. ": not running")
      vim.wait(200)
      H.eq(#shown, 0, what .. ": no report")
      H.eq(H.read(out), "the report before", what .. ": the output file is kept")
    end

    under_way()
    local before = #said
    H.ok(metrics.cancel(), "cancel stops it")
    nothing_left("cancel")
    H.eq(#said, before, "and the stopped one says nothing more: " .. all_said())
    H.falsy(metrics.cancel(), "a second one has nothing to stop")

    under_way()
    asked_to_stop()
    nothing_left("the indicator")
    H.contains(all_said(), "metrics stopped", "the indicator: it is said")

    reset()
    metrics.run({ root = dir })
    walks_stopped = 0
    H.ok(metrics.cancel(), "while the files are listed")
    H.eq(walks_stopped, 1, "the walk is stopped too")
    nothing_left("listing")

    -- A second call replaces the first.
    under_way()
    metrics.run({ root = other })
    H.contains(all_said(), "is stopped", "the first one is stopped, and that is said")
    H.ok(finished(), "the second ends")
    vim.wait(200)
    H.eq(#shown, 1, "one report")
    H.contains(table.concat(shown[1].lines, "\n"), "Lua files analyzed: 1", "of the second folder")

    -- An error while reading ends the run and is said.
    local misc = require("insights.metrics.misc")
    local real_scan = misc.scan
    misc.scan = function()
      error("planted")
    end
    reset()
    metrics.run({ root = dir })
    local ended = finished()
    misc.scan = real_scan
    H.ok(ended, "a failing analysis ends")
    H.eq(#shown, 0, "without a report")
    H.contains(all_said(), "planted", "and says why")

    -- Where it opens: asked from this window; next to it while somebody types there.
    reset()
    metrics.run({ root = other })
    local win = vim.api.nvim_get_current_win()
    H.ok(finished(), "it ends")
    H.eq(shown[1].opts.asked.win, win, "in the window it was asked from")
    local real_mode = vim.api.nvim_get_mode
    vim.api.nvim_get_mode = function()
      return { mode = "i", blocking = false }
    end
    reset()
    metrics.run({ root = other })
    ended = finished()
    vim.api.nvim_get_mode = real_mode
    H.ok(ended, "it ends")
    H.eq(shown[1].opts.asked, nil, "typing there: not in place of the buffer")
    H.eq(shown[1].opts.beside.win, win, "but beside it")
  end)

  metrics.cancel()
  vim.notify, metrics.SLICE_MS = real_notify, real_slice
  require("insights.ui.scratch").open = real_open
  walker.files_async, walker.files = real_async, real_files
  package.loaded["lib.nvim.progress"] = real_progress
  config.setup({})
  cleanup()
  drop_other()
  H.ok(ok, tostring(err))
end
