-- TESTS/ui_jump_spec.lua -- from a line of a report to the place in the file: the follow key of the scratch view. What a
-- pick in a picker opens is in ui_pick_spec.lua.

return function(H)
  local config = require("insights.config")
  config.setup({})
  local scratch = require("insights.ui.scratch")
  local dir, cleanup = H.fixture("ui-jump")
  dir = vim.fn.fnamemodify(dir, ":p"):gsub("\\", "/"):gsub("/$", "")

  ---Press the follow key on `line` in a scratch report.
  ---@param line string
  ---@return boolean ok
  ---@return any err
  local function follow(line)
    vim.cmd("silent! %bwipeout!")
    local buf = scratch.open({ line }, "jump")
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
      if map.lhs == "gf" then
        return pcall(map.callback)
      end
    end
    error("no follow key")
  end

  ---@return string name, integer lnum
  local function here()
    return vim.fs.normalize(vim.api.nvim_buf_get_name(0)), vim.api.nvim_win_get_cursor(0)[1]
  end

  local ok_body, err_body = pcall(function()
    local body = { "one", "two", "three" }
    local plain = dir .. "/plain.lua"
    vim.fn.writefile(body, plain)

    -- A colon in the file name (not on Windows, where it cannot be there).
    if vim.fn.has("win32") == 0 then
      local colon = dir .. "/a:b c.lua"
      vim.fn.writefile(body, colon)
      follow(colon .. ":2  [local] x")
      H.eq(select(1, here()), colon, "the follow key opens a file with a colon in its name")
      H.eq(select(2, here()), 2, "at the line")
    end

    -- The file got shorter since the scan (a cached index): its last line, not an error.
    local ok_follow, follow_err = follow(plain .. ":99  [local] x")
    H.ok(ok_follow, "the follow key does not raise past the end: " .. tostring(follow_err))
    H.eq(select(2, here()), 3, "it goes to the last line")

    -- `:Insights smells` indents its lines, and its paths are relative to the folder it was given.
    follow("   " .. plain .. ":2   defer      500    vim.defer_fn(f, 500)")
    H.eq(select(1, here()), plain, "an indented line is followed to the file")
    H.eq(select(2, here()), 2, "at its line")
    vim.fn.mkdir(dir .. "/proj", "p")
    vim.fn.writefile({ "-- x", "vim.defer_fn(f, 500)" }, dir .. "/proj/smelly.lua")
    vim.cmd("silent! %bwipeout!")
    require("insights.smells").run({ root = dir .. "/proj" })
    local hit
    for _, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      hit = line:find("smelly.lua:2", 1, true) and line or hit
    end
    follow(hit)
    H.eq(select(1, here()), dir .. "/proj/smelly.lua", "a report on another folder too")

    -- A string literal over several lines is one entry (`:Insights symbols strings`), and one line of a view.
    local long = { filename = plain, lnum = 1, func_type = "string", name = "[[ a\n  b\r\nc ]]" }
    local ok_long, long_err = pcall(function()
      local buf = scratch.open({
        ("%s:%d  [%s] %s"):format(long.filename, long.lnum, long.func_type, long.name),
        "second",
      }, "strings")
      return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    end)
    H.ok(ok_long, "the scratch view opens: " .. tostring(long_err))
    H.eq(#long_err, 2, "one line per entry")
    H.contains(long_err[1], "[[ a\\n  b\\nc ]]", "with the line breaks shown")
  end)

  vim.cmd("silent! %bwipeout!")
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
