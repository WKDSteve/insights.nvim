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

  rg_index.build_async, vim.notify = real_build, real_notify
  H.ok(ok, tostring(err))
end
