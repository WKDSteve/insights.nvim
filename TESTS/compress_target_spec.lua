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
  end)

  cleanup()
  for _, name in ipairs(stubbed) do
    package.loaded[name] = saved[name]
  end
  if not ok_body then
    error(err_body, 0)
  end
end
