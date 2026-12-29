-- TESTS/ui_pick_spec.lua -- insights.ui.pick, the telescope and the fzf-lua list: what `lib.nvim.pick` is asked for, and
-- what a pick opens. The engines are not there in CI: the stand-in of lib.nvim records the call and answers it. The real
-- ones open in TESTS/sheets/insights-pickers.sheet.lua.

return function(H)
  local pick = require("insights.ui.pick")
  local dir, cleanup = H.fixture("ui-pick")
  local root = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p")):gsub("/$", "")
  local start, notify = vim.fn.getcwd(), vim.notify
  local fake = require("lib.nvim.pick").testing.fake()
  local said = {}

  ---@param name string
  ---@param lines string[]
  ---@return string path
  local function file(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
    return root .. "/" .. name
  end

  ---@return string name, integer lnum
  local function here()
    return vim.fs.normalize(vim.api.nvim_buf_get_name(0)), vim.api.nvim_win_get_cursor(0)[1]
  end

  ---The options of the list `ui` opens over one entry.
  local function ask(ui, entry, title)
    pick.open(ui, { entry }, title)
    return fake.calls[#fake.calls].opts
  end

  local ok, err = pcall(function()
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    local target = file("target.lua", { "one", "two", "three" })

    for ui, engine in pairs({ telescope = "telescope", fzf = "fzf-lua" }) do
      -- ── the list ────────────────────────────────────────────────────────
      local entry =
        { filename = "lua/foo.lua", lnum = 3, col = 7, func_type = "local", name = "alpha" }
      local opts = ask(ui, entry, "My Symbols")
      H.eq(opts.engine, engine, ui .. ": this engine and no other")
      H.eq(opts.title, "My Symbols", ui .. ": the title")
      H.eq(opts.items[1], entry, ui .. ": the entries are the items")
      H.eq(opts.format(entry), "lua/foo.lua:3  [local] alpha", ui .. ": path:line  [type] name")
      H.eq(opts.text(entry), "alpha lua/foo.lua", ui .. ": the name is matched first")
      local place = opts.location(entry)
      H.eq(
        vim.fs.normalize(place.file),
        vim.fs.normalize(vim.fn.getcwd()) .. "/lua/foo.lua",
        ui .. ": the place, for the preview and the split keys"
      )
      H.eq(place.lnum, 3, ui .. ": its line")
      H.eq(place.col, 7, ui .. ": its column, where the scan knows one")
      H.eq(ask(ui, entry).title, "Project Symbols", ui .. ": a title of its own without one")

      -- a string literal over several lines is one entry, and one row
      local long =
        { filename = "a.lua", lnum = 1, func_type = "string", name = "[[ a\n  b\r\nc ]]" }
      H.eq(opts.format(long), "a.lua:1  [string] [[ a\\n  b\\nc ]]", ui .. ": line breaks shown")

      -- an entry without a place is a row, and picking it opens nothing
      H.eq(opts.format({}), "?:0  [?] ?", ui .. ": an empty entry")
      H.eq(opts.location({}), nil, ui .. ": has no place")
      vim.cmd("silent! %bwipeout!")
      ask(ui, {})
      fake:pick({})
      H.eq(select(1, here()), "", ui .. ": picking it opens nothing")

      -- ── a pick ──────────────────────────────────────────────────────────
      ---@param e table
      local function choose(e)
        vim.cmd("silent! %bwipeout!")
        ask(ui, e)
        fake:pick(e)
      end
      choose({ filename = target, lnum = 2 })
      H.eq(select(1, here()), target, ui .. ": a pick opens the file")
      H.eq(select(2, here()), 2, ui .. ": at the line")
      -- a cached index of a file that got shorter
      choose({ filename = target, lnum = 99 })
      H.eq(select(2, here()), 3, ui .. ": the last line of a file that is shorter by now")
      if vim.fn.has("win32") == 0 then
        local colon = file("a:b c.lua", { "one", "two" })
        choose({ filename = colon, lnum = 2 })
        H.eq(select(1, here()), colon, ui .. ": a file with a colon in its name")
      end

      -- ── the engine is not there ─────────────────────────────────────────
      said = {}
      local calls = #fake.calls
      fake:engines({ [engine] = "it is not installed" })
      pick.open(ui, { entry }, "t")
      fake:engines({})
      H.eq(#fake.calls, calls, ui .. ": no other engine takes over")
      H.contains(
        table.concat(said, "\n"),
        "it is not installed",
        ui .. ": and the user is told why"
      )
    end

    -- ── fzf-lua answered from another window ──────────────────────────────
    -- Its window stays open while another one is entered.
    local elsewhere = root .. "/elsewhere"
    vim.fn.mkdir(elsewhere, "p")
    vim.fn.writefile({ "other project" }, elsewhere .. "/target.lua")
    local item = { filename = "target.lua", lnum = 2 }
    local function windows()
      vim.cmd("silent! only | enew")
      local asked = vim.api.nvim_get_current_win()
      vim.cmd("new")
      vim.cmd.lcd(vim.fn.fnameescape(elsewhere))
      local other = vim.api.nvim_get_current_win()
      vim.api.nvim_set_current_win(asked)
      vim.cmd.lcd(vim.fn.fnameescape(root))
      ask("fzf", item)
      return asked, other, vim.api.nvim_win_get_buf(other)
    end

    local asked, other, shown = windows()
    vim.api.nvim_set_current_win(other)
    fake:pick(item)
    H.eq(vim.api.nvim_win_get_buf(other), shown, "the window gone to keeps its file")
    local opened = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(asked))
    H.eq(vim.fs.normalize(opened), target, "the pick opens where it was asked for")
    H.eq(vim.api.nvim_win_get_cursor(asked)[1], 2, "at its line")

    said = {}
    asked, other, shown = windows()
    local later = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(asked, later)
    vim.api.nvim_set_current_win(other)
    fake:pick(item)
    H.eq(vim.api.nvim_win_get_buf(other), shown, "with that window in other use neither changes")
    H.eq(vim.api.nvim_win_get_buf(asked), later, "nor the one it was asked in")
    H.contains(table.concat(said, "\n"), "not opened: target.lua:2", "and it is said")

    -- ── `:Telescope resume` ───────────────────────────────────────────────
    -- The list comes back after a pick, over the file that pick has opened.
    vim.cmd("silent! only | enew")
    vim.cmd.lcd(vim.fn.fnameescape(root))
    ask("telescope", item)
    fake:pick(item)
    H.ok(fake:resume(), "telescope: the list comes back")
    local second = file("second.lua", { "one", "two", "three" })
    fake:pick({ filename = "second.lua", lnum = 3 })
    H.eq(select(1, here()), second, "telescope: and its next pick opens, too")
  end)

  fake:restore()
  vim.notify = notify
  vim.cmd("silent! only | silent! %bwipeout!")
  -- the window left over stands in the fixture: Windows does not remove the working directory of a process
  vim.cmd.cd(vim.fn.fnameescape(start))
  cleanup()
  if not ok then
    error(err, 0)
  end
end
