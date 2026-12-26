-- TESTS/todos_first_paint_spec.lua -- the first highlight of a big buffer does not stop the editor: its parse runs in
-- slices and the marks follow when the tree is there.
---@diagnostic disable: duplicate-set-field

---@param H table
return function(H)
  local ok, eq = H.ok, H.eq
  local uv = vim.uv or vim.loop
  local config = require("insights.config")
  config.setup({ todos = { highlight = { debounce_ms = 10 } } })
  local mod = require("insights.todos.highlight")

  local lines = {}
  for i = 1, 8000 do
    lines[i] = i % 7 == 0 and "-- TODO: invented"
      or ("local v = { a = %d, c = function(x) return x + %d end }"):format(i, i)
    if i % 190 == 0 then
      lines[i] = "do"
    elseif i % 190 == 1 and i > 1 then
      lines[i] = "end"
    end
  end
  local had = vim.api.nvim_get_current_buf()
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "lua"
  vim.api.nvim_set_current_buf(buf)
  local function marks()
    return #vim.api.nvim_buf_get_extmarks(buf, mod.NS, 0, -1, {})
  end

  -- a parse given up at once ('redrawtime') must not leave the buffer waiting for good
  local redrawtime = vim.o.redrawtime
  vim.o.redrawtime = 1
  mod.refresh(buf)
  vim.o.redrawtime = redrawtime
  eq(marks(), 0, "given up: nothing is marked")

  local from = uv.hrtime()
  mod.refresh(buf)
  ok((uv.hrtime() - from) / 1e6 < 200, "the call returns at once")
  eq(marks(), 0, "the tree is not there yet")
  mod.refresh(buf) -- a second ask while it parses does nothing
  ok(
    vim.wait(20000, function()
      return marks() > 0
    end, 5),
    "the marks follow"
  )

  -- after a change the old marks stay until the new tree is there
  local before = marks()
  vim.api.nvim_buf_set_lines(buf, 100, 101, false, { "local changed = 1" })
  mod.refresh(buf)
  ok(marks() >= before - 2, "no blank in between")

  -- a small buffer is marked on the spot
  local small = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_lines(small, 0, -1, false, { "-- TODO: invented" })
  vim.bo[small].filetype = "lua"
  vim.api.nvim_set_current_buf(small)
  mod.refresh(small)
  ok(#vim.api.nvim_buf_get_extmarks(small, mod.NS, 0, -1, {}) > 0, "small: at once")

  vim.api.nvim_set_current_buf(had)
  mod.clear(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.api.nvim_buf_delete(small, { force = true })
  config.setup({})
end
