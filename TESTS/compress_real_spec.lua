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
  if vim.fn.executable("tar") == 0 or vim.fn.executable("zip") == 0 then
    print("      (skipped: needs tar and zip)")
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

    -- The default output folder lies inside the project: what this feature writes there is no part of the project,
    -- anything else in a folder called `compressed` is. The brackets would be a pattern to the archivers.
    put("own [x]/a.txt")
    put("own [x]/compressed/mine.txt")
    local own = child([[
      local compress = require("insights.compress")
      for i = 1, 2 do
        compress.compress(dir .. "/own [x]", { engine = "tar", outdir = "" }, done)
        finished(2 * i - 1)
        compress.compress(dir .. "/own [x]", { engine = "zip", outdir = "" }, done)
        finished(2 * i)
      end
      local base = "'" .. dir .. "/own [x]/compressed/own [x]"
      result = { sh("tar tzf " .. base .. ".tar.gz'"), sh("unzip -Z1 " .. base .. ".zip'"), out }
    ]])
    H.ok(own[3][4].ok, "both engines run twice: " .. tostring(own[3][4].msg))
    H.ok(vim.tbl_contains(own[1], "own [x]/compressed/mine.txt"), "a file of the project is packed")
    H.falsy(vim.tbl_contains(own[1], "own [x]/compressed/own [x].tar.gz"), "tar: not itself")
    H.falsy(vim.tbl_contains(own[1], "own [x]/compressed/file-list.txt"), "nor the listing")
    H.ok(vim.tbl_contains(own[2], "own [x]/compressed/mine.txt"), "zip packs that file too")
    H.falsy(vim.tbl_contains(own[2], "own [x]/compressed/own [x].zip"), "zip: not itself")
    H.falsy(vim.tbl_contains(own[2], "own [x]/compressed/file-list.txt"), "nor the listing")

    -- A run that fails leaves the archive of the last one alone, and a run that works replaces it: `zip` adds to an
    -- existing file, so a source file deleted since stayed in the archive.
    put("keep/a.txt")
    put("keep/b.txt")
    local keep = child([[
      local compress = require("insights.compress")
      local base = dir .. "/keep/compressed/keep"
      result = {}
      for i, engine in ipairs({ "tar", "zip" }) do
        local file = base .. (engine == "tar" and ".tar.gz" or ".zip")
        local list = engine == "tar" and "tar tzf " or "unzip -Z1 "
        compress.compress(dir .. "/keep", { engine = engine, outdir = "" }, done)
        finished(3 * i - 2)
        -- a broken archiver in front of the real one
        local bin = dir .. "/bin"
        vim.fn.mkdir(bin, "p")
        local fake = '#!/bin/sh\nfor a in "$@"; do case "$a" in /*keep.*) echo broken > "$a";; esac; done\nexit 2'
        vim.fn.writefile(vim.split(fake, "\n"), bin .. "/" .. engine)
        vim.fn.setfperm(bin .. "/" .. engine, "rwxr-xr-x")
        local platform = require("insights.util.platform")
        local run_shell = platform.run_shell
        platform.run_shell = function(cmd, cb)
          return run_shell("PATH='" .. bin .. "':$PATH; " .. cmd, cb)
        end
        compress.compress(dir .. "/keep", { engine = engine, outdir = "" }, done)
        finished(3 * i - 1)
        platform.run_shell = run_shell
        local after_failure = sh(list .. "'" .. file .. "'")
        vim.fn.rename(dir .. "/keep/b.txt", dir .. "/b.txt")
        compress.compress(dir .. "/keep", { engine = engine, outdir = "" }, done)
        finished(3 * i)
        result[i] = { after_failure = after_failure, after_delete = sh(list .. "'" .. file .. "'") }
        vim.fn.rename(dir .. "/b.txt", dir .. "/keep/b.txt")
      end
      result.out = out
      result.files = vim.fn.readdir(dir .. "/keep/compressed")
      result = { result[1], result[2], out, result.files }
    ]])
    for i, engine in ipairs({ "tar", "zip" }) do
      H.falsy(keep[3][3 * i - 1].ok, engine .. ": the broken run reports a failure")
      H.ok(
        vim.tbl_contains(keep[i].after_failure, "keep/b.txt"),
        engine .. ": and the previous archive is still whole"
      )
      H.ok(keep[3][3 * i].ok, engine .. ": the next run works: " .. tostring(keep[3][3 * i].msg))
      H.ok(vim.tbl_contains(keep[i].after_delete, "keep/a.txt"), engine .. ": it has the files")
      H.falsy(
        vim.tbl_contains(keep[i].after_delete, "keep/b.txt"),
        engine .. ": a file deleted since is not in the new archive"
      )
    end
    H.eq(#keep[4], 3, "nothing half-written is left behind: " .. table.concat(keep[4], ", "))

    -- The project tree: excludes look below the project. A project that itself lives under a folder of that name
    -- was excluded as a whole.
    put("node_modules/app [1]/a b.txt")
    put("node_modules/app [1]/node_modules/dep.js")
    put("node_modules/app [1]/skip/x.txt")
    local tree = child([[
      require("insights.config").setup({ tree = {
        outdir = dir .. "/tree-out",
        exclude_patterns = { "*/node_modules/*", dir .. "/node_modules/app ?1]/skip/*" },
      } })
      vim.fn.chdir(dir .. "/node_modules/app [1]")
      local tree = require("insights.tree")
      tree.count_files(done)
      finished(1)
      tree.write_tree(done)
      finished(2)
      result = { out[1].extra, vim.fn.readfile(out[2].extra) }
    ]])
    H.eq(tree[1], 1, "the project's own file is counted, its dependencies are not")
    H.eq(tree[2][1], "a b.txt", "and listed, relative to the project")

    -- A percent sign in the project's name is text, not a replacement reference.
    put("100% %1/a.txt")
    local percent = child([[
      require("insights.config").setup({ tree = { outdir = dir .. "/tree-out" } })
      vim.fn.chdir(dir .. "/100% %1")
      local ok, err = pcall(require("insights.tree").write_tree, done)
      if ok then finished(1) end
      result = { ok, tostring(err), out[1] and out[1].extra or "" }
    ]])
    H.ok(percent[1], "write_tree does not raise: " .. percent[2])
    H.contains(percent[3], "/100% %1-tree.txt", "and names the file after the project")
  end)

  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
