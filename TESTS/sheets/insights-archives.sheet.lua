-- Feature sheet: what the real sh, tar, zip and find make of the commands of `:Insights compress`, tree and count, on
-- folders that need care: a trailing slash, `.git`, a leading dash, brackets, a run that fails, a project below
-- `node_modules`, a percent sign. compress_commands_spec checks the text of the commands; which member ends up in an
-- archive shows only here. No `feature`: CI takes the skip of such a sheet for a missing program, and on Windows this
-- one is skipped by design. The plain run on a small project is on insights-files.
return {
  id = "insights.archives",
  title = ":Insights compress, tree and count with the real tar, zip and find on awkward folders",
  sizes = { { rows = 40, cols = 160 } },
  requires = {
    {
      lua = [[vim.fn.has("win32") == 0]],
      reason = "the tar and zip engines and find are the Unix side (Windows uses PowerShell)",
    },
    {
      lua = [[vim.fn.executable("tar") == 1 and vim.fn.executable("zip") == 1 and vim.fn.executable("unzip") == 1]],
      reason = "tar, zip and unzip are needed",
    },
    {
      lua = [[vim.uv.getuid() ~= 0]],
      reason = "root reads every file: the run that has to fail would not",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua"); _G.boot()
      _G.base = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(_G.base, "p")
      require("insights").setup({ compress = { engine = "tar" }, tree = { outdir = _G.base .. "/tree-out" } })
      function _G.put(...)
        for _, rel in ipairs({ ... }) do _G.write(_G.base .. "/" .. rel, { "x" }) end
      end
      -- pack `rel` with each engine in turn; the answers are in _G.packed
      function _G.pack(rel, engines, outdir)
        _G.packed = {}
        local function step(i)
          if not engines[i] then _G.packed.done = true return end
          require("insights.compress").compress(_G.base .. "/" .. rel, { engine = engines[i], outdir = outdir or "" },
            function(ok, msg) _G.packed[i] = { ok = ok, msg = msg }; step(i + 1) end)
        end
        step(1)
      end
      -- is `member` in the archive `file`?
      function _G.has(file, member)
        local argv = file:find("%.zip$") and { "unzip", "-Z1" } or { "tar", "-tzf" }
        argv[#argv + 1] = _G.base .. "/" .. file
        local out = vim.system(argv, { text = true }):wait().stdout or ""
        return vim.tbl_contains(vim.split(out, "\n"), member)
      end
      _G.put("slash/a.txt", "git/a.txt", "git/.git/config", "git/sub/.git/config", "git/link/.git", "git/x.git/keep")
      _G.put("-dash/a.txt", "own [x]/a.txt", "own [x]/compressed/mine.txt", "keep/a.txt", "keep/b.txt")
      _G.put("node_modules/app [1]/a b.txt", "node_modules/app [1]/node_modules/dep.js", "100% %1/a.txt")
      vim.cmd.cd(vim.fn.fnameescape(_G.base)); _G.forget()]],
      note = "the folders, a helper that packs and one that looks into an archive",
    },
    { keys = ":Insights compress slash/<CR>" },
    {
      wait = [[_G.noted("/slash/compressed/slash.tar.gz")]],
      timeout = 20000,
      note = "a path with a trailing slash: the archive has the name of the folder",
    },
    { expect = [[_G.has("slash/compressed/slash.tar.gz", "slash/a.txt")]], note = "and its file" },
    { lua = [[_G.pack("git", { "tar", "zip" })]] },
    { wait = [[_G.packed.done]], timeout = 20000, note = "a folder with repositories in it" },
    {
      expect = [[_G.has("git/compressed/git.tar.gz", "git/a.txt") and not _G.has("git/compressed/git.tar.gz", "git/.git/config") and not _G.has("git/compressed/git.tar.gz", "git/sub/.git/config") and not _G.has("git/compressed/git.tar.gz", "git/link/.git")]],
      note = "tar leaves out .git, the nested one and the .git file of a worktree",
    },
    {
      expect = [[_G.has("git/compressed/git.zip", "git/a.txt") and not _G.has("git/compressed/git.zip", "git/.git/config") and not _G.has("git/compressed/git.zip", "git/sub/.git/config") and not _G.has("git/compressed/git.zip", "git/link/.git")]],
      note = "zip too",
    },
    {
      expect = [[_G.has("git/compressed/git.tar.gz", "git/x.git/keep") and _G.has("git/compressed/git.zip", "git/x.git/keep")]],
      note = "x.git is packed by both",
    },
    {
      expect = [[(function() local t = table.concat(vim.fn.readfile(_G.base .. "/git/compressed/file-list.txt"), "\n") return t:find("x.git/keep", 1, true) ~= nil and t:find("/.git", 1, true) == nil end)()]],
      note = "and the listing says the same",
    },
    { lua = [[_G.pack("-dash", { "tar", "zip" }, _G.base .. "/out")]] },
    { wait = [[_G.packed.done]], timeout = 20000, note = "a folder called -dash" },
    {
      expect = [[_G.packed[1].ok and _G.packed[2].ok and _G.has("out/-dash-compressed/-dash.zip", "-dash/a.txt")]],
      note = "is packed by tar and zip",
    },
    { lua = [[_G.pack("own [x]", { "tar", "zip", "tar", "zip" })]] },
    { wait = [[_G.packed.done]], timeout = 20000, note = "packed twice into its own folder" },
    {
      expect = [[(function() for _, ext in ipairs({ ".tar.gz", ".zip" }) do local f = "own [x]/compressed/own [x]" .. ext; for _, own in ipairs({ "own [x].tar.gz", "own [x].zip", "file-list.txt" }) do if (own:find(ext, 1, true) or own == "file-list.txt") and _G.has(f, "own [x]/compressed/" .. own) then return false end end if not _G.has(f, "own [x]/compressed/mine.txt") then return false end end return true end)()]],
      note = "no archive holds itself or the listing, both hold the project's file beside them",
    },
    { lua = [[_G.pack("keep", { "tar", "zip" })]] },
    { wait = [[_G.packed.done]], timeout = 20000, note = "a first archive" },
    {
      lua = [[vim.uv.fs_chmod(_G.base .. "/keep/b.txt", 0); _G.pack("keep", { "tar", "zip" })]],
    },
    { wait = [[_G.packed.done]], timeout = 20000, note = "b.txt cannot be read" },
    {
      expect = [[not _G.packed[1].ok and not _G.packed[2].ok]],
      note = "both runs report a failure",
    },
    {
      expect = [[_G.has("keep/compressed/keep.tar.gz", "keep/b.txt") and _G.has("keep/compressed/keep.zip", "keep/b.txt")]],
      note = "and the first archives are still whole",
    },
    { lua = [[vim.fn.delete(_G.base .. "/keep/b.txt"); _G.pack("keep", { "tar", "zip" })]] },
    { wait = [[_G.packed.done]], timeout = 20000, note = "b.txt is deleted" },
    {
      expect = [[_G.packed[1].ok and _G.packed[2].ok and not _G.has("keep/compressed/keep.tar.gz", "keep/b.txt") and not _G.has("keep/compressed/keep.zip", "keep/b.txt")]],
      note = "it is in no new archive",
    },
    {
      expect = [[#vim.fn.readdir(_G.base .. "/keep/compressed") == 3]],
      note = "two archives and the listing, nothing half-written",
    },
    {
      lua = [[vim.cmd.cd(vim.fn.fnameescape(_G.base .. "/node_modules/app [1]")); _G.forget()]],
    },
    { keys = ":Insights count<CR>" },
    {
      wait = [[_G.noted("files: 1")]],
      timeout = 8000,
      note = "a project below node_modules: its file counts, its own node_modules does not",
    },
    { lua = [[vim.cmd.cd(vim.fn.fnameescape(_G.base .. "/100% %1")); _G.forget()]] },
    { keys = ":Insights tree<CR>" },
    {
      wait = [[_G.noted("/tree-out/100% %1-tree.txt")]],
      timeout = 8000,
      note = "a percent sign in the name of the project",
    },
    {
      expect = [[vim.fn.readfile(_G.base .. "/tree-out/100% %1-tree.txt")[1] == "a.txt"]],
      note = "the tree lists its file",
    },
  },
}
