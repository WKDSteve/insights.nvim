---@module 'insights.tree.names'
---@brief Which project root owns which tree file name in the outdir.
---
--- Two projects with the same folder name would both write `<outdir>/<proj>-tree.txt`. A small JSON file in the
--- outdir (`.tree-names.json`) remembers the root behind each file name: the first root keeps the plain name, another
--- one of the same name gets `<parent>-<proj>`, then `<parent>-<proj>-2`, and so on. A reader only gets a name its
--- own root has, so it never reads another project's tree.
local M = {}

local json = require("lib.nvim.fs.json")

local uv = vim.uv or vim.loop
local fn = vim.fn

local STORE = ".tree-names.json"

-- Claims of this session that the store did not take (broken beyond repair, write-protected, a folder in its place),
-- by tree file path. Each holds only while the file is still the one written here.
---@type table<string, { root: string, stamp: string }>
local unsaved = {}

---@internal
---A root as it is compared: Windows does not tell paths apart by case.
---@param root string
---@return string
local function fold_root(root)
  return fn.has("win32") == 1 and fn.tolower(root) or root
end

---@internal
---A file name as it is compared: neither Windows nor macOS tells file names apart by case.
---@param name string
---@return string
local function fold_name(name)
  return (fn.has("win32") == 1 or fn.has("mac") == 1) and fn.tolower(name) or name
end

---@internal
---The root as it is stored.
---@param root string
---@return string
local function root_id(root)
  local real = uv.fs_realpath(root) or root
  if fn.has("win32") == 1 then
    real = real:gsub("\\", "/")
  end
  return (real:gsub("(.)/+$", "%1"))
end

---@internal
---@param path string
---@return string|nil
local function stamp(path)
  local st = uv.fs_stat(path)
  return st and ("%d:%d:%d"):format(st.size, st.mtime.sec, st.mtime.nsec) or nil
end

---@internal
---The stored names with their roots. A store that is missing, broken or unreadable says nothing.
---@param outdir string
---@return table<string, string>
local function load(outdir)
  local data = json.read(outdir .. "/" .. STORE)
  local files = {}
  if type(data) == "table" and type(data.files) == "table" then
    for name, root in pairs(data.files) do
      if type(name) == "string" and type(root) == "string" then
        files[name] = root
      end
    end
  end
  return files
end

---@internal
---The name of this root's tree file, or the one it would get.
---@param outdir string
---@param fmt string   `outfile_fmt`, `%s` is the project name
---@param root string  the project folder
---@param files table<string, string>
---@return string name
---@return boolean own  the root has this name already
local function choose(outdir, fmt, root, files)
  local owners = {}
  for name, owner in pairs(files) do
    owners[fold_name(name)] = fold_root(owner)
  end
  for path, claim in pairs(unsaved) do
    local name = path:sub(#outdir + 2)
    if path:sub(1, #outdir + 1) == outdir .. "/" and stamp(path) == claim.stamp then
      owners[fold_name(name)] = fold_root(claim.root)
    end
  end
  local me = fold_root(root_id(root))

  local function named(proj)
    return (
      fmt:gsub("%%s", function()
        return proj -- a function: in a replacement string `%` is special
      end)
    )
  end
  -- A format without `%s` is one file for every project: it belongs to whoever wrote it last.
  if not fmt:find("%s", 1, true) then
    return fmt, owners[fold_name(fmt)] == me
  end

  local proj = fn.fnamemodify(root, ":t")
  local parent = fn.fnamemodify(root, ":h:t") ---@type string?
  if parent == "" or (parent and parent:find("[:/\\]")) then
    parent = nil -- directly below a drive or the root folder
  end
  local function candidate(i)
    if i == 1 then
      return named(proj)
    end
    local base = parent and (parent .. "-" .. proj) or proj
    local n = parent and i - 1 or i
    return named(n == 1 and base or (base .. "-" .. n))
  end

  -- A name this root has wins over an earlier one that became free.
  local has_one = vim.tbl_contains(vim.tbl_values(owners), me)
  local free, i = nil, 0
  repeat
    i = i + 1
    local name = candidate(i)
    local owner = owners[fold_name(name)]
    if owner == me then
      return name, true
    end
    -- The plain name may be there without an owner (written before the store): it goes to who writes first. A
    -- prefixed one that is there may be the plain name of another project.
    if not free and not owner and (i == 1 or not uv.fs_stat(outdir .. "/" .. name)) then
      free = name
    end
  until free and (not has_one or i >= 1000)
  ---@cast free -nil -- the loop ends with a name
  return free, false
end

---@internal
---Run `body` with the store locked against other editors. Without the lock it runs all the same.
---@param outdir string
---@param body fun()
local function locked(outdir, body)
  local ran = false
  local ok, with_lock = pcall(require, "lib.nvim.fs.with_lock")
  if ok then
    with_lock(outdir .. "/" .. STORE, function()
      ran = true
      body()
      return nil
    end)
  end
  if not ran then
    body()
  end
end

---The tree file of this project, or nil when none was written for it.
---@param outdir string
---@param fmt string
---@param root string
---@return string|nil path
function M.find(outdir, fmt, root)
  local name, own = choose(outdir, fmt, root, load(outdir))
  return own and (outdir .. "/" .. name) or nil
end

---The path this project's tree has or would get. Records nothing.
---@param outdir string
---@param fmt string
---@param root string
---@return string path
function M.path(outdir, fmt, root)
  return outdir .. "/" .. choose(outdir, fmt, root, load(outdir))
end

---Write this project's tree: `write` gets the file to write, and the name is recorded once it answered true.
---@param outdir string
---@param fmt string
---@param root string
---@param write fun(path: string): boolean
---@return string path
---@return boolean written
function M.write(outdir, fmt, root, write)
  local path, written
  locked(outdir, function()
    local files = load(outdir)
    local name = choose(outdir, fmt, root, files)
    path = outdir .. "/" .. name
    written = write(path)
    if not written then
      return
    end
    local id = root_id(root)
    if files[name] == id then
      unsaved[path] = nil
      return
    end
    for other in pairs(files) do
      if fold_name(other) == fold_name(name) then
        files[other] = nil
      end
    end
    files[name] = id
    local saved = json.write(outdir .. "/" .. STORE, { files = files })
    local now = stamp(path)
    unsaved[path] = (not saved and now) and { root = id, stamp = now } or nil
  end)
  return path, written
end

return M
