-- TESTS/symbols_scan_cwd_spec.lua — what the three `scan_cwd` say and hand back: the wording of each scanner, the one
-- warning for files that could not be read, the ignored folders, the path and the order of the matches, and that a scan
-- asks the scanner's own functions. What they find is symbols_ts_lua_spec.lua.

return function(H)
  if not pcall(vim.treesitter.get_string_parser, "", "lua") then
    print("      (skipped: the Lua Tree-sitter parser is unavailable here)")
    return
  end

  -- The scanners make their notifier when they load, so the stand-in is there first.
  local said = {}
  local real_notify = package.loaded["insights.util.notify"]
  package.loaded["insights.util.notify"] = {
    create = function(prefix)
      local function at(level)
        return function(msg)
          said[#said + 1] = level .. " " .. prefix .. " " .. msg
        end
      end
      return { info = at("info"), warn = at("warn"), error = at("error") }
    end,
  }
  local cases = {
    { name = "ts_lua", with = "with Tree-sitter", first = "a_one", type = nil },
    { name = "ts_lua_tables", with = "for tables", first = "a_tbl", type = "table" },
    { name = "ts_lua_strings", with = "for strings", first = '"a_str"', type = "string" },
  }
  for _, c in ipairs(cases) do
    package.loaded["insights.symbols." .. c.name] = nil
    c.scanner = require("insights.symbols." .. c.name)
  end

  local dir, cleanup = H.fixture("scan-cwd-says")
  local original_cwd = vim.fn.getcwd()

  local ok, err = pcall(function()
    vim.fn.mkdir(dir .. "/empty", "p")
    vim.fn.mkdir(dir .. "/full", "p")

    vim.fn.chdir(dir .. "/empty")
    for _, c in ipairs(cases) do
      said = {}
      H.eq(#c.scanner.scan_cwd(), 0, c.name .. ": a folder without Lua files has no matches")
      H.eq(#said, 1, c.name .. ": and says so once")
      H.eq(said[1], ("warn [insights.symbols.%s] no Lua files found in cwd"):format(c.name))
    end

    vim.fn.writefile(
      { "local function z_one() end", "local z_tbl = {}", 'local s = "z_str"' },
      dir .. "/full/a.lua"
    )
    vim.fn.writefile(
      { "local function a_one() end", "local a_tbl = {}", 'local s = "a_str"' },
      dir .. "/full/b.lua"
    )
    vim.fn.chdir(dir .. "/full")
    for _, c in ipairs(cases) do
      said = {}
      local found = c.scanner.scan_cwd()
      H.eq(#said, 1, c.name .. ": a clean scan says one thing")
      H.eq(
        said[1],
        ("info [insights.symbols.%s] scanning 2 Lua files %s…"):format(c.name, c.with),
        c.name .. ": the wording"
      )
      H.eq(#found, 2, c.name .. ": one match of each file")
      local in_b = 0
      for _, m in ipairs(found) do
        H.eq(m.func_type, c.type, c.name .. ": the kind of the match")
        if vim.fs.basename(m.filename) == "b.lua" then
          in_b = in_b + 1
          H.eq(m.name, c.first, c.name .. ": the match carries the file it is in")
        end
      end
      H.eq(in_b, 1, c.name .. ": the file name is on the match of its file only")
    end

    -- What lies in an ignored folder is neither read nor counted. The walk of lib.nvim skips these folders on its own by
    -- now, so it is replaced by one that lists them: what is left out here is left out by the scanners' own list. The
    -- files are not on disk, one that is not left out shows as a file that could not be read.
    local walker = require("lib.nvim.fs.collect_recursive")
    for _, c in ipairs(cases) do
      for _, ignored in ipairs({
        "/.git/x.lua",
        "/node_modules/x.lua",
        "/.cache/x.lua",
        "/build/x.lua",
        "/dist/x.lua",
        "/target/x.lua",
        "/src/build/deep/x.lua",
        "\\node_modules\\x.lua",
      }) do
        said = {}
        local orig = walker.files_with_ext
        walker.files_with_ext = function(root)
          return { root .. ignored, root .. "/b.lua" }
        end
        local called, found = pcall(c.scanner.scan_cwd)
        walker.files_with_ext = orig
        local what = c.name .. " " .. ignored
        H.ok(called, what .. ": does not raise")
        H.eq(#said, 1, what .. ": the ignored file is not read")
        H.contains(said[1], "scanning 1 Lua files", what .. ": and not counted")
        H.eq(#found, 1, what .. ": the other file is scanned")
        H.eq(found[1].name, c.first, what)
      end
    end

    -- A broken parser fails on every file: one warning with the count and the first reason, not one per file.
    for _, c in ipairs(cases) do
      said = {}
      local orig = vim.treesitter.get_string_parser
      vim.treesitter.get_string_parser = function()
        error("forced failure", 0)
      end
      local called, found = pcall(c.scanner.scan_cwd)
      vim.treesitter.get_string_parser = orig
      H.ok(called, c.name .. ": a missing parser does not raise")
      H.eq(#found, 0, c.name .. ": nothing is found")
      H.eq(#said, 2, c.name .. ": the start and one warning for both files")
      H.eq(
        said[2],
        ("warn [insights.symbols.%s] 2/2 file(s) could not be Tree-sitter scanned "):format(c.name)
          .. "(could not get Lua Tree-sitter parser: forced failure)"
      )
    end

    -- A tree that cannot be made has a reason of its own, in every scanner.
    for _, c in ipairs(cases) do
      local orig = vim.treesitter.get_string_parser
      vim.treesitter.get_string_parser = function()
        return {
          parse = function()
            return {}
          end,
        }
      end
      local called, matches, why = pcall(c.scanner.scan_text, "local x = 1")
      vim.treesitter.get_string_parser = orig
      H.ok(called, c.name .. ": no tree does not raise")
      H.eq(#matches, 0, c.name .. ": no tree, no matches")
      H.eq(why, "Tree-sitter parse failed: no syntax tree produced", c.name .. ": and the reason")
    end

    -- The files go through the scanner's own `scan_text`, looked up at the time of the scan.
    for _, c in ipairs(cases) do
      local orig, seen = c.scanner.scan_text, 0
      c.scanner.scan_text = function(text)
        seen = seen + 1
        return orig(text)
      end
      local called = pcall(c.scanner.scan_cwd)
      c.scanner.scan_text = orig
      H.ok(called and seen == 2, c.name .. ": each file is read through scan_text")
    end
  end)

  vim.fn.chdir(original_cwd)
  cleanup()
  for _, c in ipairs(cases) do
    package.loaded["insights.symbols." .. c.name] = nil
  end
  package.loaded["insights.util.notify"] = real_notify
  if not ok then
    error(err, 0)
  end
end
