-- Feature sheet: what `:Insights compress` packs on Windows, with the real PowerShell and the real command. The Unix
-- side is insights-archives. compress_powershell_spec looks at the entries one by one with a stand-in for the platform
-- layer; here everything from the command line of the editor to the finished zip is the real thing. No `feature`: CI
-- takes the skip of such a sheet for a missing program, and off Windows this one is skipped by design.
return {
  id = "insights.archives-windows",
  title = ":Insights compress with the real PowerShell on folders with .git, brackets and links",
  sizes = { { rows = 40, cols = 160 } },
  requires = {
    {
      lua = [[vim.fn.has("win32") == 1 and vim.fn.executable("powershell") == 1]],
      reason = "the PowerShell engine is the Windows side",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua"); _G.boot()
      _G.base = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(_G.base, "p")
      require("insights").setup({})
      for _, rel in ipairs({ "a.txt", "sub/b.txt", ".git/config", "sub/.git/config", "link/.git", "link/c.txt",
        "x.git/keep", "bare/.git/config", "compressed/mine.txt" }) do
        _G.write(_G.base .. "/app [1] it's/" .. rel, { "x" })
      end
      _G.write(_G.base .. "/store/dep.txt", { "x" })
      _G.app = _G.base .. "/app [1] it's"
      assert(vim.uv.fs_symlink(_G.base .. "/store", _G.app .. "/dep", { dir = true, junction = true }))
      _G.zip = _G.app .. "/compressed/app [1] it's.zip"
      -- the entries of the archive without the name of the folder, sorted and joined
      function _G.entries()
        local file = _G.zip:gsub("'", "''")
        local out = vim.system({ "powershell", "-NoProfile", "-NonInteractive", "-Command",
          "Add-Type -AssemblyName System.IO.Compression.FileSystem; $z = [IO.Compression.ZipFile]::OpenRead('" .. file
          .. "'); $z.Entries | ForEach-Object { $_.FullName }; $z.Dispose()" }, { text = true }):wait().stdout or ""
        local all = vim.split(vim.trim(out), "\n")
        for i, entry in ipairs(all) do all[i] = entry:gsub("^app %[1%] it's/", "") end
        table.sort(all)
        return table.concat(all, " ")
      end
      vim.cmd.cd(vim.fn.fnameescape(_G.app)); _G.forget()]],
      note = "a project with a visible .git at four places and a junction to a folder beside it",
    },
    { keys = ":Insights compress<CR>" },
    {
      wait = [[_G.noted("compressed →")]],
      timeout = 20000,
      note = "the project is packed",
    },
    {
      expect = [[_G.entries() == "a.txt bare/ compressed/mine.txt link/c.txt sub/b.txt x.git/keep"]],
      note = "no .git at any depth, x.git and the project's own file are in, the junction is not entered",
    },
    {
      expect = [[(function() local t = table.concat(vim.fn.readfile(_G.app .. "/compressed/file-list.txt"), "\n"):gsub("\\", "/") return t:find("/x.git/keep", 1, true) ~= nil and t:find("/.git", 1, true) == nil and t:find("dep", 1, true) == nil end)()]],
      note = "and the listing says the same",
    },
    { lua = [[_G.forget()]] },
    -- `!`: without it the archive that is there now is asked about first
    { keys = ":Insights! compress<CR>" },
    { wait = [[_G.noted("compressed →")]], timeout = 20000, note = "packed a second time" },
    {
      expect = [[_G.entries() == "a.txt bare/ compressed/mine.txt link/c.txt sub/b.txt x.git/keep"]],
      note = "neither the first archive nor the listing is in the second",
    },
    {
      expect = [[#vim.fn.readdir(_G.app .. "/compressed") == 3]],
      note = "the archive, the listing and the project's file: nothing half-written",
    },
    {
      lua = [[vim.uv.fs_rmdir(_G.app .. "/dep")]],
      note = "the junction goes before the folder is removed",
    },
  },
}
