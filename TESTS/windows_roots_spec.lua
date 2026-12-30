-- TESTS/windows_roots_spec.lua — a project whose folder is given as an 8.3 short name or as the root of a drive: the
-- paths of the reports stay relative to it, the archive is made, and `D:/` is not read as the current folder of `D:`.

return function(H)
  if vim.fn.has("win32") ~= 1 then
    print("n/a  8.3 names and drives are Windows-only")
    return
  end

  local cwd = vim.fn.getcwd()
  local dir, cleanup = H.fixture("windows-roots")
  local long = dir .. "/a long folder name"
  vim.fn.mkdir(long .. "/lua/sub", "p")
  vim.fn.writefile({ "local x = 1", "vim.wait(3000)" }, long .. "/lua/abc.lua")
  vim.fn.writefile({ "return require('abc')" }, long .. "/lua/sub/ghi.lua")
  vim.fn.writefile({ "a b" }, long .. "/notes of it.md")

  ---@return string|nil
  local function short_name()
    for i = 1, 9 do
      local candidate = dir .. "/ALONGF~" .. i
      local real = vim.uv.fs_realpath(candidate)
      if real and vim.fs.basename(vim.fs.normalize(real)) == "a long folder name" then
        return candidate
      end
    end
  end

  local analyzer = require("insights.metrics.analyzer")

  local function short_root(short)
    local state = require("insights.metrics").scan(short, false)
    local folders = vim.tbl_keys(state.folder_summary)
    table.sort(folders)
    H.eq(table.concat(folders, " "), "lua lua/sub", "metrics: folders relative to the root")
    H.eq(
      require("insights.metrics.misc").scan(short).markdown.files[1].rel,
      "notes of it.md",
      "metrics: documentation files"
    )
    H.eq(require("insights.smells").magic_numbers(short)[1].rel, "lua/abc.lua", "smells")

    -- the import scan without ripgrep
    local executable = vim.fn.executable
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.executable = function()
      return 0
    end
    vim.fn.chdir(short)
    local ok, data = pcall(require("insights.imports").scan_cwd)
    vim.fn.executable = executable
    vim.fn.chdir(cwd)
    H.ok(ok, tostring(data))
    H.eq(data.entries[1].filename, "lua/sub/ghi.lua", "imports: relative to the project")

    if vim.fn.executable("powershell") ~= 1 then
      print("n/a  no powershell: the archive is not checked")
      return
    end
    local packed, msg
    require("insights.compress").compress(
      short,
      { engine = "powershell", outdir = "" },
      function(o, m)
        packed, msg = o, m
      end
    )
    vim.wait(60000, function()
      return packed ~= nil
    end, 20)
    H.ok(packed, "compress: " .. tostring(msg))
    H.eq(
      vim.fn.filereadable(long .. "/compressed/a long folder name.zip"),
      1,
      "the archive has the name of the folder"
    )
    local list = table.concat(vim.fn.readfile(long .. "/compressed/file-list.txt"), "\n")
    H.contains(list, "abc.lua")
    H.excludes(list, ".zip", "the archive is not packed into itself")
  end

  local function drive_root()
    local drive = dir:sub(1, 2)
    local walker = require("lib.nvim.fs.collect_recursive")
    local real, walked = walker.files, nil
    ---@diagnostic disable-next-line: duplicate-set-field
    walker.files = function(root, opts)
      walked = root
      H.ok(opts.ignore(root .. "/docs", true), "`docs` below the drive is left out")
      H.falsy(opts.ignore(root .. "/lua", true), "`lua` is not")
      return vim.tbl_filter(function(path)
        return not opts.ignore(path, false)
      end, { root .. "/lua/x.lua", root .. "/lua/x.txt" })
    end
    vim.fn.chdir(dir)
    local ok, files = pcall(analyzer.list_files, drive, "*.lua")
    walker.files = real
    H.ok(ok, tostring(files))
    H.eq(vim.uv.fs_realpath(walked), vim.uv.fs_realpath(drive .. "/"), "the drive is walked")
    H.eq(table.concat(files, " "), drive .. "/lua/x.lua", "and its files are named below it")

    local todos = require("insights.todos")
    local scan, seen = todos.scan, nil
    ---@diagnostic disable-next-line: duplicate-set-field
    todos.scan = function(opts)
      seen = { opts.cwd, vim.fs.normalize(vim.fn.getcwd()) }
      return {}
    end
    local installed = package.loaded["insights.util.installed"]
    package.loaded["insights.util.installed"] = function()
      return true
    end
    local ran, code = pcall(require("insights.cli").run, { "todos", "--root=" .. drive .. "/" })
    todos.scan, package.loaded["insights.util.installed"] = scan, installed
    vim.fn.chdir(cwd)
    H.ok(ran, tostring(code))
    H.eq(code, 0)
    H.eq(seen[1], drive .. "/", "the command line scans the drive")
    H.eq(seen[2]:lower(), (drive .. "/"):lower(), "and works in its root")

    local system, argv = vim.system, nil
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(cmd)
      argv = cmd
      return {}
    end
    pcall(require("insights.patterns").scan_async, drive, function() end)
    vim.system = system
    H.eq(argv[#argv], "--root=" .. drive .. "/", "patterns hands the drive to its child")
  end

  local done, e = pcall(function()
    drive_root()
    local short = short_name()
    if short then
      short_root(short)
    else
      print("n/a  this drive has no 8.3 names")
    end
  end)
  vim.fn.chdir(cwd)
  cleanup()
  if not done then
    error(e, 0)
  end
end
