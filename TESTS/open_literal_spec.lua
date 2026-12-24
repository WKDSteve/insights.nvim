-- TESTS/open_literal_spec.lua -- files and folders are taken by their real names, whatever characters a name holds.

local windows = vim.fn.has("win32") == 1
---@type string[]
local names = {
  "plain.md",
  "with space.md",
  "ümläut.md",
  "$LITERAL_NAME.md",
  "`mkdir marker`.md",
  "+x.md",
  "50%.md",
  "#1.md",
  "[1].md",
}
if not windows then
  table.insert(names, "line\nbreak.md") -- no file can have this name on Windows
end

local work, cwd

---@param rel string
---@return string
local function put(rel)
  local path = work .. "/" .. rel
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write("one\ntwo\nthree\n")
  f:close()
  return path
end

---The name of the buffer in the current window.
---@return string
local function shown()
  return vim.fs.normalize(vim.api.nvim_buf_get_name(0), { expand_env = false })
end

---Whether a name was read as syntax: that makes this folder.
---@return boolean
local function marked()
  return vim.uv.fs_stat(work .. "/marker") ~= nil
end

local function begin()
  cwd = vim.fn.getcwd()
  work = vim.fn.tempname()
  vim.fn.mkdir(work, "p")
  work = vim.fs.normalize(assert(vim.uv.fs_realpath(work)), { expand_env = false })
  vim.api.nvim_set_current_dir(work)
  vim.env.LITERAL_NAME = "expanded"
end

local function finish()
  vim.env.LITERAL_NAME = nil
  vim.api.nvim_set_current_dir(cwd)
  vim.fn.delete(work, "rf")
end

return function(H)
  begin()
  local ok, err = pcall(function()
    local jump = require("insights.ui.jump")
    local definition = require("insights.imports.definition")
    local resolve = require("insights.imports.resolve")
    local module_path = resolve.module_path
    for _, name in ipairs(names) do
      local path = put(name)
      vim.cmd("enew")
      jump.open(path, 2)
      H.eq(shown(), path, "report line")
      H.eq(vim.api.nvim_win_get_cursor(0)[1], 2, "its line")
      vim.cmd("enew")
      jump.open(name, 9)
      H.eq(shown(), path, "a relative report line")
      vim.cmd("enew")
      ---@diagnostic disable-next-line: duplicate-set-field
      resolve.module_path = function()
        return path
      end
      definition.reveal({ module = "m" })
      resolve.module_path = module_path
      H.eq(shown(), path, "definition")
      H.eq(marked(), false, "nothing ran: " .. name)
    end

    -- the folder of the command line tool
    local cli = require("insights.cli")
    local stdout = io.stdout
    for _, name in ipairs(names) do
      local root = work .. "/roots/" .. name
      vim.fn.mkdir(root, "p")
      put("roots/" .. name .. "/a.lua")
      io.stdout = { write = function() end } -- luacheck: ignore 122
      local ran, code = pcall(cli.run, { "todos", "--root=" .. root })
      io.stdout = stdout -- luacheck: ignore 122
      H.ok(ran, tostring(code))
      H.eq(code, 0, "exit code: " .. name)
      H.eq(vim.fs.normalize(vim.fn.getcwd(), { expand_env = false }), root, "folder")
      vim.api.nvim_set_current_dir(work)
      H.eq(marked(), false, "nothing ran: " .. name)
    end
  end)
  finish()
  assert(ok, err)
end
