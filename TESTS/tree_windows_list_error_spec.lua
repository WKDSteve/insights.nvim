-- TESTS/tree_windows_list_error_spec.lua -- an error of `Get-ChildItem` is not swallowed by the Windows listing.
--
-- The real PowerShell and a real error, without touching any permission: a folder whose name ends in a dot, which only
-- the `\\?\` spelling of a path reaches. Windows PowerShell finds no such folder when it gets to list it.

return function(H)
  if vim.fn.has("win32") ~= 1 or vim.fn.executable("powershell") ~= 1 then
    print("n/a  no Windows PowerShell")
    return
  end

  local uv = vim.uv
  local tree = require("insights.tree")
  local config = require("insights.config")
  local real_cwd = vim.fn.getcwd()

  local root = vim.fs.normalize(real_cwd) .. "/TESTS/.fixture-tree-list-error"

  ---@param path string
  local function extended(path)
    return "\\\\?\\" .. path:gsub("/", "\\")
  end

  -- The dotted folders, removed by hand: nothing else can delete them.
  local dotted = { root .. "/proj", root .. "/skipped/node_modules", root .. "/only" }
  local function remove_all()
    for _, parent in ipairs(dotted) do
      uv.fs_unlink(extended(parent) .. "\\trail.\\inner.txt")
      uv.fs_rmdir(extended(parent) .. "\\trail.")
    end
    vim.fn.delete(root, "rf")
  end

  ---@param parent string
  local function unreachable(parent)
    vim.fn.mkdir(parent, "p")
    assert(uv.fs_mkdir(extended(parent) .. "\\trail.", 448))
    local fd = assert(uv.fs_open(extended(parent) .. "\\trail.\\inner.txt", "w", 420))
    uv.fs_close(fd)
  end

  ---@param call fun(cb: fun(ok: boolean, msg: string))
  ---@return boolean ok
  ---@return string msg
  local function answer(call)
    local done, ok, msg
    call(function(o, m)
      done, ok, msg = true, o, m
    end)
    H.ok(
      vim.wait(30000, function()
        return done
      end, 20),
      "the listing ends"
    )
    return ok, msg
  end

  local ok_body, err_body = pcall(function()
    remove_all()
    for i, parent in ipairs(dotted) do
      unreachable(parent)
      if i < 3 then
        vim.fn.writefile({ "x" }, (i == 1 and parent or (root .. "/skipped")) .. "/a.txt")
      end
    end
    local outdir = root .. "/out"
    config.setup({ tree = { outdir = outdir, exclude_patterns = { "*/node_modules/*" } } })

    -- A folder that cannot be listed: the rest is written, and said to be incomplete.
    vim.fn.chdir(root .. "/proj")
    local ok, msg = answer(tree.write_tree)
    H.eq(ok, false, "a partial list is not reported as written: " .. msg)
    H.contains(msg, "tree written, but incomplete", "but as incomplete")
    H.contains(msg, "Get-ChildItem: ", "with what Get-ChildItem said")
    H.contains(msg, "trail", "about that folder")
    H.eq(H.read(outdir .. "/proj-tree.txt"), "a.txt", "what could be listed is in the file")

    ok, msg = answer(tree.count_files)
    H.eq(ok, false, "nor is its count reported as the count")
    H.contains(msg, "files: 1, incomplete", "which says so")
    H.contains(msg, "Get-ChildItem: ", "with the reason")

    -- Below an excluded folder nothing of the tree is missing.
    vim.fn.chdir(root .. "/skipped")
    ok, msg = answer(tree.write_tree)
    H.eq(ok, true, "an error in an excluded folder does not count: " .. msg)
    H.eq(H.read(outdir .. "/skipped-tree.txt"), "a.txt", "the tree is whole")

    -- Nothing was listed at all.
    vim.fn.chdir(root .. "/only")
    ok, msg = answer(tree.write_tree)
    H.eq(ok, false, "no list is a failure")
    H.contains(msg, "tree write failed", "reported as one")
    H.contains(msg, "Get-ChildItem: ", "with the reason")
    ok, msg = answer(tree.count_files)
    H.eq(ok, false, "nor a count")
    H.contains(msg, "count failed", "and no count of zero")
  end)

  vim.fn.chdir(real_cwd)
  config.setup({})
  remove_all()
  if not ok_body then
    error(err_body, 0)
  end
end
