-- TESTS/compress_commands_spec.lua -- what insights.compress and insights.tree ask the shell for, on paths that need
-- care, and what they make of its answer.
--
-- No shell is started: `insights.util.platform` is a stand-in that records the command and, for an archiver, writes
-- the output file named in it. What the real tar, zip and find do with the commands is on the test sheet
-- (TESTS/sheets/insights-archives.sheet.lua).

return function(H)
  local config = require("insights.config")
  local replaced = { "insights.util.platform", "insights.compress", "insights.tree" }
  local saved = {}
  for _, name in ipairs(replaced) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  local calls = {}
  local written ---@type string|nil  the output file the last archiver command named
  local archiver ---@type fun(out: string): boolean  what the archiver does with its output file
  package.loaded["insights.util.platform"] = {
    is_windows = function()
      return false
    end,
    run_shell = function(cmd, cb)
      calls[#calls + 1] = cmd
      local out = cmd:match(" %-czf (.-) %-C ") or cmd:match("zip %-r (.-%.zip%S*) ")
      local ok = true
      if out then
        written = out:gsub("^['\"]", ""):gsub("['\"]$", "")
        ok = archiver(written)
      end
      cb(ok, "", ok and "" or "disk full")
    end,
  }
  local compress = require("insights.compress")
  local tree = require("insights.tree")
  local quoted = vim.fn.shellescape

  local dir, cleanup = H.fixture("compress-commands")
  local before = vim.fn.getcwd()

  ---@param path string
  ---@param text string
  local function put(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ text }, path)
  end

  ---@param engine "tar"|"zip"
  ---@param path string
  ---@param outdir string|nil
  ---@return string cmd  the archiver's command
  ---@return boolean ok
  ---@return string msg
  local function pack(engine, path, outdir)
    calls = {}
    local ok, msg
    compress.compress(path, { engine = engine, outdir = outdir or "" }, function(o, m)
      ok, msg = o, m
    end)
    return calls[2] or "", ok, msg
  end

  local ok_body, err_body = pcall(function()
    archiver = function(out)
      vim.fn.writefile({ "archive" }, out)
      return true
    end

    -- `:Insights compress <dir>` hands over the path with a trailing slash.
    vim.fn.mkdir(dir .. "/slash", "p")
    local slash, _, slash_msg = pack("tar", dir .. "/slash/")
    H.contains(slash_msg, "/slash/compressed/slash.tar.gz", "the archive has the directory's name")
    H.contains(slash, " -C " .. quoted(dir) .. " " .. quoted("slash"), "and so has its member")

    -- tar compares the pattern with the member names, which are relative: an absolute path never fits one.
    H.contains(slash, "--exclude=" .. quoted(".git") .. " ", "tar leaves out .git by its bare name")

    -- A directory whose name starts with a dash is a name, not an option.
    vim.fn.mkdir(dir .. "/-dash", "p")
    for _, engine in ipairs({ "tar", "zip" }) do
      local dash = pack(engine, dir .. "/-dash", dir .. "/out")
      H.contains(dash, " " .. quoted("./-dash"), engine .. " gets -dash as a path")
      H.excludes(dash, " " .. quoted("-dash"), engine .. ": and not as an option")
    end

    -- The default output folder lies inside the project: what is written there now is left out, each file by its
    -- name. The brackets would be a pattern to the archivers.
    vim.fn.mkdir(dir .. "/own [x]", "p")
    for engine, ext in pairs({ tar = ".tar.gz", zip = ".zip" }) do
      local own = pack(engine, dir .. "/own [x]")
      local excludes = own:sub((own:find("--exclude", 1, true)))
      local base = "own \\[x\\]/compressed/"
      -- What an archiver writes while it runs, this one or that of another Neovim.
      H.ok(
        vim.fs.basename(written):find("^own %[x%]" .. vim.pesc(ext) .. "%.%d+%.part$"),
        engine .. " writes to a name the pattern below covers: " .. written
      )
      local parts = "own \\[x\\]" .. ext .. ".*.part"
      for _, file in ipairs({ "own \\[x\\]" .. ext, parts, "file-list.txt" }) do
        H.contains(excludes, quoted(base .. file), engine .. " leaves out " .. file)
      end
      H.excludes(
        excludes,
        "compressed/*",
        engine .. ": not the whole folder, it may be the project's"
      )
      H.excludes(excludes, quoted("own \\[x\\]/compressed"), engine .. ": in no spelling")
    end

    -- A failed run leaves the archive of the last one alone; a run that works replaces it, and never hands the old
    -- one to the archiver (zip would add to it).
    vim.fn.mkdir(dir .. "/keep", "p")
    for engine, ext in pairs({ tar = ".tar.gz", zip = ".zip" }) do
      local file = dir .. "/keep/compressed/keep" .. ext
      put(file, "last archive")
      archiver = function(out)
        vim.fn.writefile({ "half" }, out)
        return false
      end
      local _, ok_broken, msg_broken = pack(engine, dir .. "/keep")
      H.falsy(ok_broken, engine .. ": the broken run is a failure")
      H.contains(msg_broken, "disk full", "with the reason")
      H.eq(H.read(file), "last archive", engine .. ": the last archive is still there")
      local found
      archiver = function(out)
        found = vim.fn.filereadable(out) == 1 and H.read(out) or nil
        vim.fn.writefile({ "new archive" }, out)
        return true
      end
      local _, ok_new = pack(engine, dir .. "/keep")
      H.ok(ok_new, engine .. ": the next run works")
      -- tar gets an empty file: one that appears while it reads the folder is a change that fails the run. zip takes
      -- an empty file for a broken archive.
      H.eq(found, engine == "tar" and "" or nil, engine .. ": what lies there when it starts")
      H.eq(H.read(file), "new archive", engine .. ": and its result takes the place")
      vim.fn.delete(file)
    end
    H.eq(
      table.concat(vim.fn.readdir(dir .. "/keep/compressed"), " "),
      "",
      "nothing half-written is left behind"
    )

    -- `find -path` sees absolute paths: a pattern with a leading `*` starts at the project, or a project below a
    -- `node_modules` excludes itself. An absolute pattern stays as it is.
    local cmd = tree._internal.build_tree_cmd("/x/node_modules/app [1]", {
      "*/node_modules/*",
      "/x/node_modules/app ?1]/skip/*",
    })
    H.contains(
      cmd,
      "-not -path " .. quoted("/x/node_modules/app \\[1\\]*/node_modules/*"),
      "the pattern is anchored at the project"
    )
    H.contains(
      cmd,
      "-not -path " .. quoted("/x/node_modules/app ?1]/skip/*"),
      "an absolute one not"
    )

    -- A percent sign in the project's name is text, not a replacement reference.
    vim.fn.mkdir(dir .. "/100% %1", "p")
    config.setup({ tree = { outdir = dir .. "/tree-out" } })
    vim.fn.chdir(dir .. "/100% %1")
    local file
    local raised, raise_err = pcall(tree.write_tree, function(_, _, path)
      file = path
    end)
    H.ok(raised, "write_tree does not raise: " .. tostring(raise_err))
    H.contains(file, "/100% %1-tree.txt", "the file is named after the project")
  end)

  vim.fn.chdir(before)
  for _, name in ipairs(replaced) do
    package.loaded[name] = saved[name]
  end
  config.setup({})
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
