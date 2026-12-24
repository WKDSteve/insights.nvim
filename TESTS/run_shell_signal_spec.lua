-- TESTS/run_shell_signal_spec.lua -- a shell command ended by a signal did not succeed.
--
-- `vim.system` reports a process the OOM killer (or a user's `kill`) ended as `code = 0, signal = 9`. No shell is
-- started: `vim.system` is a stand-in that answers with the result under test.

return function(H)
  local platform = require("insights.util.platform")
  local real_system = vim.system

  ---@param res table
  ---@return boolean|nil ok
  ---@return string|nil stderr
  local function run(res)
    vim.system = function(_, _, on_exit)
      on_exit(res)
      return {}
    end
    local got, err
    platform.run_shell("true", function(ok, _, stderr)
      got, err = ok, stderr
    end)
    vim.wait(1000, function()
      return got ~= nil
    end, 5)
    return got, err
  end

  local ok_body, err_body = pcall(function()
    H.eq(run({ code = 0, signal = 0, stdout = "x", stderr = "" }), true, "exit 0 is a success")
    H.eq(run({ code = 1, signal = 0, stdout = "", stderr = "no" }), false, "exit 1 is none")
    local ok, err = run({ code = 0, signal = 9, stdout = "half", stderr = "" })
    H.eq(ok, false, "a killed command is none either")
    H.contains(err, "signal 9", "and the reason names the signal")
  end)

  vim.system = real_system
  if not ok_body then
    error(err_body, 0)
  end
end
