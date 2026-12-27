-- TESTS/compress_blank_path_spec.lua -- `:Insights compress my dir` is one folder where the line can mean nothing else.
--
-- The line is one path when it names a folder as a whole and its first word is none; with both there it is refused,
-- and `path outdir` stays what it was. Driven through the real `:Insights` command; compress is a recorder, so
-- nothing is archived. The folders are real, empty ones in a fixture.

return function(H)
  local calls = {} ---@type string[]
  local module, registry = "insights.compress", "insights.bindings.usrcmds"
  local saved, saved_registry = package.loaded[module], package.loaded[registry]
  package.loaded[module] = {
    compress = function(path, compress_cfg)
      calls[#calls + 1] = vim.fn.fnamemodify((path:gsub("[/\\]+$", "")), ":t")
        .. "|"
        .. compress_cfg.outdir
    end,
  }
  package.loaded[registry] = nil

  local cfg = require("insights.config").get()
  local compress_cfg = cfg.compress
  cfg.compress = vim.tbl_extend("force", compress_cfg or {}, { enable = true, outdir = "def" })

  local notify = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function() end

  local dir, cleanup = H.fixture("compress-blank-path")
  local cwd = vim.fn.getcwd()
  local ok, err = pcall(function()
    for _, name in ipairs({ "my dir", "my old  dir", "two", "two words", "plain" }) do
      vim.fn.mkdir(dir .. "/" .. name, "p")
    end
    vim.cmd("cd " .. vim.fn.fnameescape(dir))
    require(registry).setup()

    ---@param cmd string
    ---@return string
    local function run(cmd)
      calls = {}
      -- A refusal may surface as an error of the command; the recorded calls are the verdict.
      pcall(vim.api.nvim_command, cmd)
      vim.wait(20)
      return table.concat(calls, " ; ")
    end

    H.eq(run("Insights compress my dir"), "my dir|def", "the line is the folder")
    H.eq(run("Insights compress my old  dir"), "my old  dir|def", "more words, blanks as typed")
    H.eq(run("Insights compress my\\ dir"), "my dir|def", "control: escaped blank")
    H.eq(run("Insights compress my\\ dir out"), "my dir|out", "control: escaped blank and outdir")
    H.eq(run("Insights compress plain out"), "plain|out", "control: path and outdir")
    H.eq(run("Insights compress plain ."), "plain|.", "control: the folder itself as outdir")
    H.eq(run("Insights compress two words"), "", "folder or folder and outdir: nothing runs")
    H.eq(run("Insights compress my dir out"), "", "blank path and outdir: nothing runs")
    H.eq(run("Insights compress no such folder"), "", "no folder of that name: nothing runs")
  end)

  vim.cmd("cd " .. vim.fn.fnameescape(cwd))
  cleanup()
  vim.notify = notify
  cfg.compress = compress_cfg
  package.loaded[module], package.loaded[registry] = saved, saved_registry
  pcall(vim.api.nvim_del_user_command, "Insights")
  H.ok(ok, tostring(err))
end
