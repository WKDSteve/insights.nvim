-- TESTS/tree_find_error_spec.lua -- an error of `find` is not lost in the Unix listing pipeline.
--
-- The platform check is a stand-in, so the Unix command is built on every system, and it is run in a real `sh` with
-- the real `sed` and `sort`. Only `find` is replaced, by a shell function that lists what the case says and ends
-- with the status the case says.

return function(H)
  if vim.fn.executable("sh") ~= 1 then
    print("n/a  no sh to run the listing command with")
    return
  end

  local platform = require("insights.util.platform")
  local tree = require("insights.tree")
  local config = require("insights.config")
  local real_is_windows, real_run_shell = platform.is_windows, platform.run_shell
  local real_shellslash = vim.o.shellslash
  local real_cwd = vim.fn.getcwd()

  -- what the stand-in `find` answers: names below the project, its complaint, its exit status
  local found, complaint, status

  local dir, cleanup = H.fixture("tree-find-error")
  local project, outdir = dir .. "/proj", dir .. "/out"
  local target = outdir .. "/proj-tree.txt"

  ---@return string
  local function stand_in()
    local body = {}
    for _, name in ipairs(found) do
      -- `$1` of `find` is the folder it was asked to list
      body[#body + 1] = ([[printf '%%s\n' "$1/%s"]]):format(name)
    end
    if complaint then
      body[#body + 1] = ("echo '%s' >&2"):format(complaint)
    end
    body[#body + 1] = "return " .. status
    return "find() { " .. table.concat(body, "; ") .. "; }\n"
  end

  ---@param call fun(cb: fun(ok: boolean, msg: string))
  ---@return boolean ok
  ---@return string msg
  local function answer(call)
    local ok, msg
    call(function(o, m)
      ok, msg = o, m
    end)
    return ok, msg
  end

  local ok_body, err_body = pcall(function()
    platform.is_windows = function()
      return false
    end
    platform.run_shell = function(cmd, cb)
      local res = vim.system({ "sh", "-lc", stand_in() .. cmd }, { text = true }):wait()
      cb(res.code == 0, res.stdout or "", res.stderr or "", res.code)
    end
    -- forward slashes in the working directory and `'...'` from shellescape, as on Unix
    vim.o.shellslash = true
    vim.fn.mkdir(project, "p")
    vim.fn.mkdir(outdir, "p")
    config.setup({ tree = { outdir = outdir, exclude_patterns = {} } })
    vim.fn.chdir(project)

    -- A list with nothing wrong.
    found, complaint, status = { "b.lua", "a.lua" }, nil, 0
    local ok, msg = answer(tree.write_tree)
    H.eq(ok, true, "a listing without an error is the tree: " .. tostring(msg))
    H.eq(H.read(target), "a.lua\nb.lua", "below the project and sorted")

    -- `find` could not read a folder.
    found, complaint, status = { "c.lua" }, "find: ./locked: Permission denied", 1
    ok, msg = answer(tree.write_tree)
    H.eq(ok, false, "a partial list is not reported as written")
    H.contains(msg, "tree written, but incomplete", "but as incomplete")
    H.contains(msg, "find: ./locked: Permission denied", "with what find said")
    H.eq(H.read(target), "c.lua", "what could be listed is in the file")

    ok, msg = answer(tree.count_files)
    H.eq(ok, false, "nor is its count reported as the count")
    H.contains(msg, "files: 1, incomplete", "which says so")
    H.contains(msg, "find: ./locked: Permission denied", "with the reason")

    -- Nothing was listed at all: the file of the run before stays.
    found = {}
    ok, msg = answer(tree.write_tree)
    H.eq(ok, false, "no list is a failure")
    H.contains(msg, "tree write failed", "reported as one")
    H.eq(H.read(target), "c.lua", "and the file is not emptied")
    ok, msg = answer(tree.count_files)
    H.eq(ok, false, "nor a count")
    H.contains(msg, "count failed", "and no count of zero")

    -- The command itself passes the status of `find` on, in one of its own.
    found, complaint, status = { "d.lua" }, nil, 2
    local cmd = tree._internal.build_tree_cmd(vim.fn.getcwd(), {})
    local res = vim.system({ "sh", "-lc", stand_in() .. cmd }, { text = true }):wait()
    H.eq(res.code, 3, "the listing command ends with its status for a failed find")
    H.eq((res.stdout or ""):gsub("%s+$", ""), "d.lua", "and prints what there is")
  end)

  platform.is_windows, platform.run_shell = real_is_windows, real_run_shell
  vim.o.shellslash = real_shellslash
  vim.fn.chdir(real_cwd)
  config.setup({})
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end

  -- `run_shell` hands the exit status on; no shell is started for this one.
  local real_system = vim.system
  vim.system = function(_, _, on_exit)
    on_exit({ code = 3, signal = 0, stdout = "", stderr = "" })
    return {}
  end
  local code
  platform.run_shell("true", function(_, _, _, c)
    code = c
  end)
  vim.wait(1000, function()
    return code ~= nil
  end, 5)
  vim.system = real_system
  H.eq(code, 3, "run_shell passes the exit status to the callback")
end
