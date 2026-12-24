-- TESTS/compress_real_spec.lua -- insights.compress and insights.tree with the real `sh`, `tar`, `zip`, `find`.
--
-- compress_tree_spec.lua reads the commands; what they do (which member ends up in the archive, what is left after a
-- failure) shows only when they run. They run in a headless Neovim of its own (`nvim -l`): the process guard of the
-- suite allows no shell in this one. @spawn

return function(H)
  if vim.fn.has("win32") == 1 then
    print("      (skipped: the tar/zip engines are Unix-only)")
    return
  end

  local dir, cleanup = H.fixture("compress-real")
  local root = vim.fs.normalize(vim.fn.getcwd())
  local lib = vim.api.nvim_get_runtime_file("lua/lib/nvim/cross/run/init.lua", false)[1]
    or vim.api.nvim_get_runtime_file("lua/lib/nvim/cross/run.lua", false)[1]
  lib = vim.fs.normalize(lib):gsub("/lua/lib/nvim/cross/run.*$", "")

  local PRELUDE = [[
vim.opt.rtp:prepend(%q)
vim.opt.rtp:prepend(%q)
local out = {}
local function finished(n) vim.wait(20000, function() return #out >= n end, 10) end
local function done(ok, msg, extra) out[#out + 1] = { ok = ok, msg = msg, extra = extra } end
local function sh(cmd)
  local r = vim.system({ "sh", "-c", cmd }, { text = true }):wait()
  return vim.split(vim.trim(r.stdout), "\n")
end
local dir = %q
]]

  ---Run `body` in a Neovim of its own; it leaves its answer in `result`.
  ---@param body string
  ---@return any
  local function child(body)
    local script = dir .. "/child.lua"
    local text = PRELUDE:format(lib, root, dir)
      .. "local result\n"
      .. body
      .. "\nio.stdout:write('RESULT' .. vim.json.encode(result))\n"
    vim.fn.writefile(vim.split(text, "\n"), script)
    local res = vim
      .system({ vim.v.progpath, "--headless", "-u", "NONE", "-l", script }, { text = true })
      :wait(30000)
    local json = (res.stdout or ""):match("RESULT(.*)$")
    H.ok(json, "the child answered: " .. (res.stderr or ""))
    return vim.json.decode(json)
  end

  ---@param rel string
  ---@param text string|nil
  local function put(rel, text)
    vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. rel), "p")
    vim.fn.writefile({ text or "x" }, dir .. "/" .. rel)
  end

  local ok_body, err_body = pcall(function()
    -- `:Insights compress <dir>` hands over the path with a trailing slash.
    put("slash/a.txt")
    local slash = child([[
      require("insights.compress").compress(dir .. "/slash/", { engine = "tar", outdir = "" }, done)
      finished(1)
      result = { out[1], sh("tar tzf '" .. dir .. "/slash/compressed/slash.tar.gz'") }
    ]])
    H.ok(slash[1].ok, "a path with a trailing slash is compressed: " .. tostring(slash[1].msg))
    H.ok(vim.tbl_contains(slash[2], "slash/a.txt"), "into an archive named after the directory")

    -- `.git` stays out, the project's own and a nested one, as in the listing and the other engines.
    put("git/a.txt")
    put("git/.git/config")
    put("git/sub/.git/config")
    put("git/x.git/keep.txt")
    local git = child([[
      require("insights.compress").compress(dir .. "/git", { engine = "tar", outdir = "" }, done)
      finished(1)
      result = sh("tar tzf '" .. dir .. "/git/compressed/git.tar.gz'")
    ]])
    H.ok(vim.tbl_contains(git, "git/a.txt"), "the files are in the archive")
    H.ok(vim.tbl_contains(git, "git/x.git/keep.txt"), "a folder that only ends in .git too")
    H.falsy(vim.tbl_contains(git, "git/.git/config"), "the repository data is not")
    H.falsy(vim.tbl_contains(git, "git/sub/.git/config"), "nor that of a nested repository")

    -- A directory whose name starts with a dash is a name, not an option.
    put("-dash/a.txt")
    local dash = child([[
      local compress = require("insights.compress")
      compress.compress(dir .. "/-dash", { engine = "tar", outdir = dir .. "/out" }, done)
      finished(1)
      compress.compress(dir .. "/-dash", { engine = "zip", outdir = dir .. "/out" }, done)
      finished(2)
      result = out
    ]])
    H.ok(dash[1].ok, "tar packs a directory called -dash: " .. tostring(dash[1].msg))
    H.ok(dash[2].ok, "and so does zip: " .. tostring(dash[2].msg))
    -- NEXT
  end)

  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
