-- TESTS/shared_waiters_spec.lua -- callers that join a running index build each get their answer.
--
-- The build is stubbed (no process is started) and answers "cancelled", so nothing is saved.

return function(H)
  local rg_index = require("insights.symbols.rg_index")
  local config = require("insights.config")
  config.setup({})

  local real_build, real_notify = rg_index.build_async, vim.notify
  local finish, builds, said = nil, 0, {}
  rg_index.build_async = function(_, done)
    builds = builds + 1
    finish = done
  end
  vim.notify = function(msg, level)
    said[#said + 1] = { msg = tostring(msg), level = level }
  end

  local ok, err = pcall(function()
    local answers = {}
    rg_index.get_async(config.get(), true, function()
      error("first waiter is broken")
    end)
    rg_index.get_async(config.get(), true, function(entries, msg)
      answers[#answers + 1] = { entries, msg }
    end)
    rg_index.get_async(config.get(), true, function(entries, msg)
      answers[#answers + 1] = { entries, msg }
    end)
    H.eq(builds, 1, "the later callers join the running build")

    finish({}, {}, {}, true)
    H.eq(#answers, 2, "a waiter that raises does not take the answer from the others")
    H.eq(answers[2][2], "symbol index cancelled", "with the status line of the build")

    vim.wait(200, function()
      return #said > 0
    end, 5)
    H.eq(#said, 1, "the failure is reported once")
    H.contains(said[1].msg, "first waiter is broken", "with its cause")
    H.eq(said[1].level, vim.log.levels.ERROR, "as an error")
  end)

  -- A build that cannot even be started is reported, and frees its tree for the next request.
  if ok then
    ok, err = pcall(function()
      said, builds = {}, 0
      rg_index.build_async = function()
        builds = builds + 1
        error("no build today")
      end
      local answered = 0
      local function ask()
        rg_index.get_async(config.get(), true, function()
          answered = answered + 1
        end)
      end
      ask()
      ask()
      H.eq(builds, 2, "the second request starts its own build")
      H.eq(answered, 0, "no entries are made up for a build that never ran")
      H.eq(#said, 2, "each failure is reported")
      H.contains(said[1].msg, "no build today", "with its cause")
      H.eq(said[1].level, vim.log.levels.ERROR, "as an error")
    end)
  end

  -- A build that answers and then fails while the result is settled frees its tree too.
  if ok then
    local cache = require("insights.scan.cache")
    local real_save = cache.save_async
    ok, err = pcall(function()
      said, builds = {}, 0
      local cfg = vim.deepcopy(config.get())
      cfg.symbols.cache.enabled = true
      cache.save_async = function()
        error("disk says no")
      end
      rg_index.build_async = function(_, done)
        builds = builds + 1
        finish = done
      end
      local answered = 0
      local function ask()
        rg_index.get_async(cfg, true, function()
          answered = answered + 1
        end)
      end
      ask()
      -- Raises without the guard, as it would into the event loop.
      pcall(
        finish,
        { { filename = "a.lua" } },
        {},
        { total_files = 1, total_symbols = 1, duration = 0 },
        false
      )
      ask()
      H.eq(builds, 2, "the next request starts its own build")
      H.eq(answered, 0, "no entries are made up for a build that failed")
      H.eq(#said, 1, "the failure is reported")
      H.contains(said[1].msg, "disk says no", "with its cause")
      finish({}, {}, {}, true)
    end)
    cache.save_async = real_save
  end

  rg_index.build_async, vim.notify = real_build, real_notify
  H.ok(ok, tostring(err))
end
