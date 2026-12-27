-- TESTS/harness.lua — tiny assertion helper shared by the spec files.
-- Handed to each spec by testing.nvim (dialect "h", see .testing.lua).

local H = {}

--- Assert equality; raises a descriptive error on mismatch (caught by the runner).
---@param a any # actual
---@param b any # expected
---@param msg string|nil
function H.eq(a, b, msg)
  if a ~= b then
    error(("FAIL %s: expected %q, got %q"):format(msg or "", tostring(b), tostring(a)), 2)
  end
end

--- Assert a truthy value.
---@param v any
---@param msg string|nil
function H.ok(v, msg)
  if not v then
    error(("FAIL %s: expected truthy, got %q"):format(msg or "", tostring(v)), 2)
  end
end

--- Assert a falsy value.
---@param v any
---@param msg string|nil
function H.falsy(v, msg)
  if v then
    error(("FAIL %s: expected falsy, got %q"):format(msg or "", tostring(v)), 2)
  end
end

--- Assert that `haystack` contains `needle` as a literal substring.
---@param haystack string
---@param needle string
---@param msg string|nil
function H.contains(haystack, needle, msg)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    error(("FAIL %s: %q does not contain %q"):format(msg or "", tostring(haystack), needle), 2)
  end
end

--- Assert that `haystack` does NOT contain `needle`.
---@param haystack string
---@param needle string
---@param msg string|nil
function H.excludes(haystack, needle, msg)
  if type(haystack) == "string" and haystack:find(needle, 1, true) then
    error(("FAIL %s: %q still contains %q"):format(msg or "", tostring(haystack), needle), 2)
  end
end

--- A scratch directory inside the repository, removed by `cleanup()`.
---
--- Inside the repo rather than in `vim.fn.tempname()` on purpose: on Windows
--- the temp path carries an 8.3 short component (`STEFAN~1`), which several
--- Vim path builtins do not see through -- a fixture there would pass on Linux
--- and quietly assert nothing locally.
---@param name string
---@return string dir, fun() cleanup
function H.fixture(name)
  local dir = vim.fs.normalize(vim.fn.getcwd()) .. "/TESTS/.fixture-" .. name
  vim.fn.delete(dir, "rf")
  vim.fn.mkdir(dir, "p")
  return dir, function()
    vim.fn.delete(dir, "rf")
  end
end

--- Run `body` while a write to `path` fails at `step`, as on a full disk. Both ways to write are covered: libuv, for
--- the file and a temporary one beside it, and `io.open`, which has cut the file before the first byte.
---@param path string
---@param step "write"|"flush"|"close"
---@param body fun()
function H.full_disk(path, step, body)
  local uv = vim.uv
  local real = { open = uv.fs_open, write = uv.fs_write, fsync = uv.fs_fsync, close = uv.fs_close }
  local io_open = io.open
  local doomed = {}
  local function no_space()
    return nil, "ENOSPC: No space left on device", "ENOSPC"
  end

  uv.fs_open = function(name, ...)
    local fd, err, code = real.open(name, ...)
    if type(fd) == "number" and name:find(path, 1, true) == 1 then
      doomed[fd] = true
    end
    return fd, err, code
  end
  uv.fs_write = function(fd, ...)
    if step == "write" and doomed[fd] then
      return no_space()
    end
    return real.write(fd, ...)
  end
  uv.fs_fsync = function(fd, ...)
    if step == "flush" and doomed[fd] then
      return no_space()
    end
    return real.fsync(fd, ...)
  end
  uv.fs_close = function(fd, ...)
    local lost = step == "close" and doomed[fd]
    doomed[fd] = nil
    if lost then
      real.close(fd)
      return no_space()
    end
    return real.close(fd, ...)
  end
  rawset(io, "open", function(name, mode)
    if name ~= path then
      return io_open(name, mode)
    end
    assert(io_open(name, mode)):close()
    return {
      write = function(self)
        if step == "write" then
          return no_space()
        end
        return self
      end,
      close = function()
        if step ~= "write" then
          return no_space()
        end
        return true
      end,
    }
  end)

  local ok, err = pcall(body)
  uv.fs_open, uv.fs_write, uv.fs_fsync, uv.fs_close = real.open, real.write, real.fsync, real.close
  rawset(io, "open", io_open)
  if not ok then
    error(err, 0)
  end
end

--- Read a file back as one string.
---@param path string
---@return string
function H.read(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or type(lines) ~= "table" then
    return ""
  end
  return table.concat(lines, "\n")
end

return H
