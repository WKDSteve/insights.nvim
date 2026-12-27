-- TESTS/tree_names_spec.lua -- the tree file holds the names as they are on disk. Real shell: on Windows the
-- listing comes from PowerShell, whose own output is in the code page of the console, not UTF-8.

return function(H)
  local windows = vim.fn.has("win32") == 1
  if vim.fn.executable(windows and "powershell" or "find") ~= 1 then
    print("n/a  no shell to list the files with")
    return
  end

  -- an umlaut, a letter no Western code page has, a `$` and a blank
  local names = { "\195\156bersicht.md", "\206\169 $HOME.txt", "sub/\230\151\165.txt" }

  local config = require("insights.config")
  local tree = require("insights.tree")
  local dir, cleanup = H.fixture("tree-names")
  local cwd = vim.fn.getcwd()

  local ok_body, err_body = pcall(function()
    for _, name in ipairs(names) do
      vim.fn.mkdir(vim.fs.dirname(dir .. "/proj/" .. name), "p")
      vim.fn.writefile({ "x" }, dir .. "/proj/" .. name)
    end
    config.setup({ tree = { outdir = dir .. "/out", exclude_patterns = {} } })
    vim.fn.chdir(dir .. "/proj")

    local done, ok, msg, path
    tree.write_tree(function(o, m, p)
      done, ok, msg, path = true, o, m, p
    end)
    H.ok(
      vim.wait(30000, function()
        return done
      end, 20),
      "the listing ends"
    )
    H.ok(ok, msg)

    local lines = vim.fn.readfile(path)
    table.sort(lines)
    local expected = vim.deepcopy(names)
    table.sort(expected)
    H.eq(table.concat(lines, "|"), table.concat(expected, "|"), "every name byte for byte")
  end)

  vim.fn.chdir(cwd)
  config.setup({})
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
