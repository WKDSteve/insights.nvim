-- TESTS/todos_parse_given_up_spec.lua -- Neovim gives a background parse up after 'redrawtime' and does not ask again:
-- the highlighter does, after a growing pause, a bounded number of times, and never beside a parse that still runs.
-- The pauses are fired by hand and the parse is a stand-in, so nothing here depends on how fast the machine is.
---@diagnostic disable: duplicate-set-field, invisible

---@param H table
return function(H)
  local ok, eq = H.ok, H.eq
  local api = vim.api
  if not pcall(vim.treesitter.get_string_parser, "", "lua") then
    print("n/a  no Lua parser")
    return
  end
  local config = require("insights.config")
  config.setup({ todos = { highlight = { debounce_ms = 10 } } })
  local mod = require("insights.todos.highlight")
  local debounce = require("lib.nvim.debounce")
  local real_new, redrawtime, had = debounce.new, vim.o.redrawtime, api.nvim_get_current_buf()

  local pauses = {} ---@type { ms: integer, live: boolean, fire: fun() }[]
  debounce.new = function(fn, ms)
    local pause = { ms = ms, live = false }
    pause.fire = function()
      pause.live = false
      fn()
    end
    pauses[#pauses + 1] = pause
    return {
      call = function()
        pause.live = true
      end,
      cancel = function()
        pause.live = false
      end,
    }
  end

  local bufs = {}
  ---A buffer over the size that is parsed on the spot, shown in the current window.
  local function big()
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
    local buf = api.nvim_create_buf(true, false)
    bufs[#bufs + 1] = buf
    api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].filetype = "lua"
    api.nvim_set_current_buf(buf)
    pauses = {}
    return buf
  end
  local function marks(buf)
    return #api.nvim_buf_get_extmarks(buf, mod.NS, 0, -1, {})
  end

  ---Every background parse of `buf` ends when `answer(err)` is called.
  local function stand_in(buf)
    local parser = assert(vim.treesitter.get_parser(buf, "lua"))
    local fake = { asked = 0 }
    local running ---@type fun(err?: string)|nil
    parser.parse = function(self, range, on_parse)
      if not on_parse or fake.done then
        return getmetatable(self).__index.parse(self, range)
      end
      ok(not running, "no parse beside a running one")
      fake.asked = fake.asked + 1
      running = on_parse
    end
    function fake.answer(err)
      local cb = assert(running, "a parse runs")
      running = nil
      fake.done = not err
      cb(err)
    end
    return fake
  end

  local passed, err = pcall(function()
    -- the real parse, given up in its first slice
    local buf = big()
    vim.o.redrawtime = 1
    mod.refresh(buf)
    vim.o.redrawtime = 600000
    eq(marks(buf), 0, "given up: nothing is marked yet")
    eq(#pauses, 1, "given up: asked again after a pause")
    pauses[1].fire()
    ok(
      vim.wait(60000, function()
        return marks(buf) > 0
      end, 5),
      "the marks come after all"
    )

    -- given up again and again: one parse at a time, longer pauses, then the end
    buf = big()
    local fake = stand_in(buf)
    mod.refresh(buf)
    local before = 0
    while true do
      mod.refresh(buf) -- an event while it parses
      fake.answer("TIMEOUT")
      local pause = pauses[fake.asked]
      if not pause then
        break
      end
      ok(pause.live and pause.ms >= before and pause.ms <= 5000, "the pause grows up to 5 s")
      before = pause.ms
      mod.refresh(buf) -- an event during the pause
      eq(fake.asked, #pauses, "nothing is asked during the pause")
      pause.fire()
      ok(fake.asked < 100, "it ends")
    end
    ok(pauses[1].ms < before, "the last pause is longer than the first")
    local asked = fake.asked
    mod.refresh(buf)
    eq(fake.asked, asked + 1, "the next event starts anew")
    fake.answer("TIMEOUT")
    eq(pauses[#pauses].ms, pauses[1].ms, "with the short pause again")
    pauses[#pauses].fire()
    fake.answer(nil)
    ok(
      vim.wait(5000, function()
        return marks(buf) > 0
      end, 5),
      "marked once the tree is there"
    )

    -- changed during the pause: the event of the change asks at once and ends the pause
    buf = big()
    fake = stand_in(buf)
    mod.refresh(buf)
    fake.answer("TIMEOUT")
    api.nvim_buf_set_lines(buf, 0, 1, false, { "local changed = 1" })
    mod.refresh(buf)
    eq(fake.asked, 2, "changed: the event does not wait for the pause")
    eq(pauses[1].live, false, "changed: the pause is over")
    pauses[1].fire()
    eq(fake.asked, 2, "changed: the old pause asks nothing")
    fake.answer("TIMEOUT")
    eq(pauses[2].ms, pauses[1].ms, "changed: with the short pause again")

    -- changed without an event (a `:write` moves the changedtick too): the pause asks for the text that is there
    api.nvim_buf_set_lines(buf, 0, 1, false, { "local changed = 2" })
    pauses[2].fire()
    eq(fake.asked, 3, "changed without an event: asked by the pause")

    -- changed while it parses: Neovim starts that parse over by itself, so the pause after it still counts
    api.nvim_buf_set_lines(buf, 0, 1, false, { "local changed = 3" })
    fake.answer("TIMEOUT")
    pauses[3].fire()
    eq(fake.asked, 4, "changed before it was given up: asked again")

    -- switched off, or the buffer gone: no pause is left, a late answer does nothing
    fake.answer("TIMEOUT")
    mod.clear(buf)
    eq(pauses[4].live, false, "cleared: the pause is over")
    pauses[4].fire()
    eq(fake.asked, 4, "cleared: not asked")
    mod.refresh(buf)
    mod.clear(buf)
    fake.answer("TIMEOUT")
    eq(#pauses, 4, "cleared while it parsed: no pause")
    mod.refresh(buf)
    mod.clear(buf)
    fake.answer(nil)
    vim.wait(20)
    eq(marks(buf), 0, "cleared while it parsed: not marked")

    buf = big()
    fake = stand_in(buf)
    mod.refresh(buf)
    fake.answer("TIMEOUT")
    api.nvim_buf_delete(buf, { force = true })
    pauses[1].fire()
    eq(fake.asked, 1, "deleted: not asked")
  end)

  debounce.new, vim.o.redrawtime = real_new, redrawtime
  if api.nvim_buf_is_valid(had) then
    api.nvim_set_current_buf(had)
  end
  for _, buf in ipairs(bufs) do
    mod.clear(buf)
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_delete(buf, { force = true })
    end
  end
  config.setup({})
  if not passed then
    error(err, 0)
  end
end
