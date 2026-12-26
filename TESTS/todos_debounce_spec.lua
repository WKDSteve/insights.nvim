-- TESTS/todos_debounce_spec.lua -- the delayed highlight pass of `insights.todos.highlight`: changes close together end in one pass, and a pass that
-- is already queued does not run once the buffer is let go.
---@diagnostic disable: duplicate-set-field

---@param H table
return function(H)
  local config = require("insights.config")
  config.setup({ todos = { highlight = { debounce_ms = 10 } } })

  local mod = require("insights.todos.highlight")
  local real, real_schedule = mod.refresh, vim.schedule
  local runs = 0
  mod.refresh = function()
    runs = runs + 1
  end
  local buf = vim.api.nvim_create_buf(true, false)

  mod.schedule(buf)
  mod.schedule(buf)
  local ran = vim.wait(2000, function()
    return runs > 0
  end, 5)
  vim.wait(60)
  local first = runs

  -- hold what is scheduled: the delay has run out, the pass is queued and has not run yet
  local held = {}
  vim.schedule = function(fn)
    held[#held + 1] = fn
  end
  mod.schedule(buf)
  vim.wait(200)
  vim.schedule = real_schedule
  mod.clear(buf)
  for _, fn in ipairs(held) do
    fn()
  end
  local after = runs

  mod.refresh = real
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  H.ok(ran, "a change is followed by a pass")
  H.eq(first, 1, "two changes, one pass")
  H.ok(#held > 0, "the pass was queued")
  H.eq(after, first, "nothing runs once the buffer is let go")
end
