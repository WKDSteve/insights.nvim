-- TESTS/compress_target_spec.lua — which folder `:Insights compress` packs, and where to.
--
-- No shell is started: `insights.util.platform` is replaced before `insights.compress` is loaded, and its
-- `run_shell` answers as an archiver that worked.

return function(H)
  local stubbed = { "insights.util.platform", "insights.compress" }
  local saved = {}
  for _, name in ipairs(stubbed) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  local ran = {}
  package.loaded["insights.util.platform"] = {
    is_windows = function()
      return false
    end,
    run_shell = function(cmd, cb)
      ran[#ran + 1] = cmd
      local part = cmd:match("%-czf [\"'](.-%.part)[\"']")
      if part then
        vim.fn.writefile({ "archive" }, part)
      end
      cb(true, "", "")
    end,
  }

  local dir, cleanup = H.fixture("compress-target")
  local saved_env = vim.env.INSIGHTS_AUDIT
  local cwd = vim.fn.getcwd()

  local ok_body, err_body = pcall(function()
    local compress = require("insights.compress")

    -- A folder that is not there is not made just to be packed empty.
    for _, outdir in ipairs({ "", dir .. "/out" }) do
      ran = {}
      local done_ok, done_msg
      compress.compress(dir .. "/mistyped/", { engine = "tar", outdir = outdir }, function(o, m)
        done_ok, done_msg = o, m
      end)
      H.eq(done_ok, false, "a missing folder is a failure")
      H.contains(done_msg, "not a directory: " .. dir .. "/mistyped", "and it is named")
      H.eq(vim.uv.fs_stat(dir .. "/mistyped"), nil, "nothing is created under its name")
      H.eq(#ran, 0, "no archiver is started")
    end
    H.eq(vim.uv.fs_stat(dir .. "/out"), nil, "and no output folder either")

    -- A file is not a folder.
    vim.fn.writefile({ "x" }, dir .. "/file.txt")
    local file_ok, file_msg
    compress.compress(dir .. "/file.txt", { engine = "tar", outdir = "" }, function(o, m)
      file_ok, file_msg = o, m
    end)
    H.eq(file_ok, false, "a file is refused")
    H.contains(file_msg, "not a directory", "as what it is not")

    -- A typed name that exists is that folder, whatever the environment says: a `$` belongs to it.
    local real = compress.compress
    local asked
    compress.compress = function(path, cfg, cb)
      asked = { path = vim.fs.normalize(path, { expand_env = false }), outdir = cfg.outdir }
      cb(true, "")
    end
    require("insights.config").setup({ deps_popup = false })
    require("insights.bindings.usrcmds").setup()
    vim.env.INSIGHTS_AUDIT = "other"
    for _, name in ipairs({ "$INSIGHTS_AUDIT", "%INSIGHTS_AUDIT%", "other" }) do
      vim.fn.mkdir(dir .. "/" .. name, "p")
    end
    vim.fn.chdir(dir)
    for _, name in ipairs({ "$INSIGHTS_AUDIT", "%INSIGHTS_AUDIT%" }) do
      vim.cmd({ cmd = "Insights", args = { "compress", name, name }, magic = { file = false } })
      H.eq(asked.path, dir .. "/" .. name, name .. " is the folder of that name")
      H.eq(asked.outdir, name, "and so is the output folder")
    end
    -- Nothing of that name: the variable is meant.
    vim.cmd({
      cmd = "Insights",
      args = { "compress", "${INSIGHTS_AUDIT}" },
      magic = { file = false },
    })
    H.eq(asked.path, dir .. "/other", "a variable is still expanded")

    -- What Tab offers for a folder with a blank is that one folder on the command line, and the next word after it
    -- stays a word of its own.
    vim.fn.mkdir(dir .. "/my stuff", "p")
    local offered = vim.fn.getcompletion("Insights compress my", "cmdline")
    H.eq(#offered, 1, "one folder starts that way")
    compress.compress = function(path, cfg, cb)
      asked = { path = vim.fs.normalize(path, { expand_env = false }), outdir = cfg.outdir }
      cb(true, "")
    end
    vim.cmd("Insights compress " .. offered[1] .. " packed")
    H.eq(asked.path, dir .. "/my stuff", "the folder that was completed")
    H.eq(asked.outdir, "packed", "and the output folder typed after it")
    compress.compress = real

    -- `metrics --file=` takes a typed path the same way.
    local metrics = require("insights.metrics")
    local real_run, opts = metrics.run, nil
    metrics.run = function(o)
      opts = o
    end
    local route = vim.fn.getcwd() .. "/$INSIGHTS_AUDIT/w.txt"
    vim.fn.writefile({ "x" }, route)
    vim.cmd({ cmd = "Insights", args = { "metrics", "--file=" .. route }, magic = { file = false } })
    metrics.run = real_run
    H.eq(opts.single_file, route, "--file= names the file that is there")

    -- The output folder of that name, on the way through the engine.
    local done_msg
    ran = {}
    compress.compress(
      dir .. "/other",
      { engine = "tar", outdir = "$INSIGHTS_AUDIT" },
      function(_, m)
        done_msg = m
      end
    )
    H.contains(done_msg, " $INSIGHTS_AUDIT/other-compressed/", "the archive goes into that folder")
  end)

  vim.fn.chdir(cwd)
  vim.env.INSIGHTS_AUDIT = saved_env
  require("insights.config").setup({})
  cleanup()
  for _, name in ipairs(stubbed) do
    package.loaded[name] = saved[name]
  end
  if not ok_body then
    error(err_body, 0)
  end
end
