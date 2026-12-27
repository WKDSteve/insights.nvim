-- TESTS/tree_collision_spec.lua -- two projects with the same folder name do not share a tree file, and `:Insights
-- clipboard` never copies another project's tree.
--
-- No shell is started and the clipboard is a stand-in: `insights.util.platform` is replaced in `package.loaded` before
-- the tree module is required. A "new session" is the module loaded again.

return function(H)
  local config = require("insights.config")

  local stubbed_modules = { "insights.util.platform", "insights.tree", "insights.tree.names" }
  local saved = {}
  for _, name in ipairs(stubbed_modules) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  local listing, listing_ok, copied = "", true, nil
  package.loaded["insights.util.platform"] = {
    is_windows = function()
      return false
    end,
    run_shell = function(_, cb)
      cb(listing_ok, listing_ok and (listing .. "\n") or "", listing_ok and "" or "no listing")
    end,
    copy_to_clipboard = function(text, on_done)
      copied = text
      on_done(true)
    end,
  }

  local tree
  local function new_session()
    package.loaded["insights.tree"] = nil
    package.loaded["insights.tree.names"] = nil
    tree = require("insights.tree")
  end
  new_session()

  local dir, cleanup = H.fixture("tree-collision")
  local cwd_before = vim.fn.getcwd()
  local windows = vim.fn.has("win32") == 1
  local folding = windows or vim.fn.has("mac") == 1

  ---@param project string  folder below the fixture
  local function enter(project)
    vim.fn.mkdir(dir .. "/" .. project, "p")
    vim.fn.chdir(dir .. "/" .. project)
  end

  ---@param outdir string
  ---@param fmt string|nil
  local function use(outdir, fmt)
    config.setup({ tree = { outdir = outdir, outfile_fmt = fmt, exclude_patterns = {} } })
  end

  ---Write the tree of `project`; its one line says whose it is.
  ---@return string name  the file name of the tree
  local function write(project)
    enter(project)
    listing, listing_ok = "tree of " .. project, true
    local ok, msg, path
    tree.write_tree(function(o, m, p)
      ok, msg, path = o, m, p
    end)
    H.ok(ok, "the tree of " .. project .. " is written: " .. tostring(msg))
    H.contains(msg, path, "and the message names the file")
    return vim.fn.fnamemodify(path, ":t")
  end

  ---@return boolean ok
  ---@return string msg
  ---@return string|nil text  what reached the clipboard
  local function clip(project)
    enter(project)
    copied = nil
    local ok, msg
    tree.copy_to_clipboard(function(o, m)
      ok, msg = o, m
    end)
    return ok, msg, copied
  end

  local function copies_own(project, what)
    local ok, msg, text = clip(project)
    H.ok(ok, what .. ": " .. msg)
    H.eq(text, "tree of " .. project, what)
  end

  local function has_none(project, what)
    local ok, msg, text = clip(project)
    H.falsy(ok, what)
    H.contains(msg, "no tree for this project yet", what)
    H.eq(text, nil, what .. ": nothing is copied")
  end

  local ok_body, err_body = pcall(function()
    local out = dir .. "/out"
    use(out)

    H.eq(write("a/app"), "app-tree.txt", "the first project keeps the plain name")
    H.eq(write("b/app"), "b-app-tree.txt", "the second one of that name gets its folder in front")
    H.eq(H.read(out .. "/app-tree.txt"), "tree of a/app", "and the first tree is not overwritten")
    copies_own("a/app", "the first project copies its own tree")
    copies_own("b/app", "and so does the second")
    has_none("c/app", "a third project of that name has no tree yet")

    H.eq(write("x/b/app"), "b-app-2-tree.txt", "a further collision gets a number")
    H.eq(write("a/app"), "app-tree.txt", "a name stays")
    H.eq(write("b/app"), "b-app-tree.txt", "for both")

    new_session()
    copies_own("a/app", "a later session finds the tree of the first project")
    copies_own("x/b/app", "and of the third")
    H.eq(write("b/app"), "b-app-tree.txt", "and writes to the same file")

    -- A tree written before the store: it belongs to the project that writes first.
    local legacy = dir .. "/legacy"
    vim.fn.mkdir(legacy, "p")
    vim.fn.writefile({ "from before" }, legacy .. "/app-tree.txt")
    use(legacy)
    has_none("a/app", "a tree without an owner is not taken for this project's")

    listing_ok = false
    enter("a/app")
    local failed, would_be
    tree.write_tree(function(o, _, p)
      failed, would_be = not o, p
    end)
    H.ok(failed, "a failing listing fails")
    H.eq(would_be, legacy .. "/app-tree.txt", "naming the file it would have written")
    has_none("a/app", "and claims nothing")

    H.eq(write("b/app"), "app-tree.txt", "the first to write takes it")
    H.eq(write("a/app"), "a-app-tree.txt", "and the next one does not")

    -- A prefixed name that is there without an owner may be the plain name of a project `b-app`.
    local taken = dir .. "/taken"
    use(taken)
    write("a/app")
    vim.fn.writefile({ "somebody's" }, taken .. "/b-app-tree.txt")
    H.eq(write("b/app"), "b-app-2-tree.txt", "it is left alone")
    H.eq(H.read(taken .. "/b-app-tree.txt"), "somebody's", "with its content")

    -- A broken store prevents nothing and is replaced.
    local broken = dir .. "/broken"
    vim.fn.mkdir(broken, "p")
    vim.fn.writefile({ "{ not json" }, broken .. "/.tree-names.json")
    use(broken)
    has_none("a/app", "a broken store gives nobody a tree")
    H.eq(write("a/app"), "app-tree.txt", "writing works with a broken store")
    new_session()
    copies_own("a/app", "which is a good one afterwards")

    vim.fn.writefile({ [[{"files":{"app-tree.txt":7},"other":[]}]] }, broken .. "/.tree-names.json")
    H.eq(write("b/app"), "app-tree.txt", "an entry that is no path says nothing")

    -- A store that cannot be read or written at all: this session still knows what it wrote.
    local blocked = dir .. "/blocked"
    vim.fn.mkdir(blocked .. "/.tree-names.json", "p")
    use(blocked)
    H.eq(write("a/app"), "app-tree.txt", "writing works without a store")
    copies_own("a/app", "and the tree can be copied")
    H.eq(write("b/app"), "b-app-tree.txt", "the second project still gets its own file")
    copies_own("a/app", "leaving the first one's")
    copies_own("b/app", "each")
    -- another editor, which has no store to tell this one, writes the plain name
    vim.fn.writefile({ "another editor's tree, longer" }, blocked .. "/app-tree.txt")
    has_none("a/app", "a file that changed since is not this project's any more")

    -- A format without `%s` is one file for all projects: it is the last writer's.
    local single = dir .. "/single"
    use(single, "tree.txt")
    H.eq(write("a/app"), "tree.txt", "the configured name")
    H.eq(write("b/app"), "tree.txt", "for every project")
    has_none("a/app", "the overwritten project has no tree")
    copies_own("b/app", "the last writer has")

    -- Case.
    local cased = dir .. "/cased"
    use(cased)
    write("a/app")
    H.eq(
      write("d/APP"),
      folding and "d-APP-tree.txt" or "APP-tree.txt",
      "names that differ in case only are one file on Windows and macOS"
    )
    copies_own("a/app", "the first tree is still there")
    if windows then
      vim.fn.chdir((dir .. "/a/app"):upper())
      copied = nil
      local ok, msg
      tree.copy_to_clipboard(function(o, m)
        ok, msg = o, m
      end)
      H.ok(ok, "the same folder spelled in another case is the same project: " .. msg)
      H.eq(copied, "tree of a/app", "with its tree")
    end
  end)

  vim.fn.chdir(cwd_before)
  for _, name in ipairs(stubbed_modules) do
    package.loaded[name] = saved[name]
  end
  config.setup({})
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
