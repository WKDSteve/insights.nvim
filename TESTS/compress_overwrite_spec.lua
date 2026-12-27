-- TESTS/compress_overwrite_spec.lua -- `:Insights compress` replaces the archive or file-list.txt of an earlier run only
-- after a yes: No and "nobody there" leave their bytes as they are, `!` does not ask.
--
-- No shell is started: `insights.util.platform` is replaced before `insights.compress` is loaded. The user interface
-- and the question are stand-ins.

return function(H)
  local api = vim.api
  local stubbed = { "insights.util.platform", "insights.compress", "insights.bindings.usrcmds" }
  local saved = {}
  for _, name in ipairs(stubbed) do
    saved[name], package.loaded[name] = package.loaded[name], nil
  end

  local runs, out_dir = 0, nil
  -- The powershell engine names its files with a backslash, which is a path on Windows only: elsewhere the zip engine.
  local windows = vim.fn.has("win32") == 1
  package.loaded["insights.util.platform"] = {
    is_windows = function()
      return true
    end,
    run_shell = function(_, on_exit)
      runs = runs + 1
      -- first the listing, then the archiver, which writes its part file
      if runs % 2 == 1 then
        -- the zip engine's command writes the list itself
        if not windows then
          local list = assert(io.open(out_dir .. "/file-list.txt", "wb"))
          list:write("new-list\n")
          list:close()
        end
        return on_exit(true, "new-list\n", "")
      end
      local f = assert(io.open(("%s/proj.zip.%d.part"):format(out_dir, vim.uv.os_getpid()), "wb"))
      f:write("new-archive")
      f:close()
      on_exit(true, "", "")
    end,
  }

  local dialog = require("lib.nvim.ui.dialog")
  local real = { ask = dialog.ask, uis = api.nvim_list_uis, notify = vim.notify }
  local asked, answer, ui = {}, false, true
  dialog.ask = function(opts)
    asked[#asked + 1] = opts
    opts.on_answer(answer)
  end
  api.nvim_list_uis = function()
    return ui and { {} } or {}
  end
  vim.notify = function() end

  local cfg = require("insights.config").get()
  local compress_cfg = cfg.compress
  cfg.compress = vim.tbl_extend(
    "force",
    compress_cfg or {},
    { enable = true, engine = windows and "powershell" or "zip", outdir = "" }
  )

  local dir, cleanup = H.fixture("compress-overwrite")

  local ok, err = pcall(function()
    local proj = vim.fs.normalize(dir) .. "/proj"
    vim.fn.mkdir(proj, "p")
    out_dir = proj .. "/compressed"
    local archive, list = out_dir .. "/proj.zip", out_dir .. "/file-list.txt"
    require("insights.bindings.usrcmds").setup()

    local function write(path, text)
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local f = assert(io.open(path, "wb"))
      f:write(text)
      f:close()
    end
    local function content(path)
      local f = io.open(path, "rb")
      if not f then
        return nil
      end
      local text = f:read("*a")
      f:close()
      return (text:gsub("\r?\n$", ""))
    end
    local function compress(bang)
      runs = 0
      vim.cmd(("Insights%s compress %s"):format(bang or "", proj:gsub(" ", "\\ ")))
    end
    local function reset(yes, has_ui)
      write(archive, "old-archive")
      write(list, "old-list")
      asked, answer, ui = {}, yes, has_ui ~= false
    end

    reset(false)
    compress()
    H.eq(#asked, 1, "no: one question for both files")
    H.eq(asked[1] and asked[1].default, 2, "No is preselected")
    H.contains(asked[1] and asked[1].question or "", "proj.zip", "it names the archive")
    H.contains(asked[1] and asked[1].question or "", "file-list.txt", "and the list")
    H.eq(runs, 0, "no: nothing run")
    H.eq(content(archive), "old-archive", "no: the archive is as it was")
    H.eq(content(list), "old-list", "no: the list is as it was")

    reset(true, false)
    compress()
    H.eq(#asked, 0, "no UI: nobody is asked")
    H.eq(runs, 0, "no UI: nothing run")
    H.eq(content(archive), "old-archive", "no UI: the archive is as it was")
    H.eq(content(list), "old-list", "no UI: the list is as it was")

    reset(true)
    compress()
    H.eq(#asked, 1, "yes: asked once")
    H.eq(content(archive), "new-archive", "yes: replaced")
    H.eq(content(list), "new-list", "yes: the list too")

    reset(false)
    compress("!")
    H.eq(#asked, 0, "`!`: no question")
    H.eq(content(archive), "new-archive", "`!`: replaced")

    -- only the list is there: asked about as well
    vim.fn.delete(archive)
    write(list, "old-list")
    asked, answer = {}, false
    compress()
    H.eq(#asked, 1, "the list alone: asked")
    H.eq(content(list), "old-list", "the list alone, no: as it was")

    vim.fn.delete(list)
    asked = {}
    compress()
    H.eq(#asked, 0, "nothing there: no question")
    H.eq(content(archive), "new-archive", "nothing there: written")
  end)

  dialog.ask, api.nvim_list_uis, vim.notify = real.ask, real.uis, real.notify
  cfg.compress = compress_cfg
  for _, name in ipairs(stubbed) do
    package.loaded[name] = saved[name]
  end
  pcall(api.nvim_del_user_command, "Insights")
  cleanup()
  H.ok(ok, tostring(err))
end
