-- TESTS/bom_spec.lua — a Lua file that starts with a UTF-8 byte order mark (Windows editors write one) is counted and
-- searched like the same file without it.

return function(H)
  local analyzer = require("insights.metrics.analyzer")
  local smells = require("insights.smells")
  local BOM = "\239\187\191"
  local dir, cleanup = H.fixture("bom")

  local function put(rel, text)
    vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. rel), "p")
    local fd = assert(io.open(dir .. "/" .. rel, "wb"))
    fd:write(text)
    fd:close()
  end

  local done, e = pcall(function()
    for name, text in pairs({
      block = "--[[\r\nin the block\r\n]]\r\nlocal a = 1\r\n",
      annotation = "---@meta\nlocal a = 1",
      blank = "\nlocal a = 1\n",
      ["only"] = "",
    }) do
      put(name .. "/plain.lua", text)
      put(name .. "/bom.lua", BOM .. text)
      local plain = analyzer.analyze_file(dir .. "/" .. name .. "/plain.lua")
      local bom = analyzer.analyze_file(dir .. "/" .. name .. "/bom.lua")
      if name == "only" then
        -- a mark alone is a line of its own to `io.lines`, and an empty one
        H.eq(bom.lines_without_comments, 0, "a file with nothing but the mark has no code")
      else
        H.eq(vim.inspect(bom), vim.inspect(plain), name .. ": same numbers with the mark")
      end
    end

    put("proj/lua/config/init.lua", "return {}\n")
    put("proj/lua/a.lua", BOM .. "local MAX_WAIT = 5000\n")
    put("proj/lua/b.lua", BOM .. "-- vim.wait(3000)\n")
    local constants = smells.hardcoded_constants(dir .. "/proj")
    H.eq(#constants, 1, "a constant on the first line is found")
    H.eq(constants[1].name, "MAX_WAIT")
    H.eq(#smells.magic_numbers(dir .. "/proj"), 0, "a comment on the first line is no call")
  end)
  cleanup()
  if not done then
    error(e, 0)
  end
end
