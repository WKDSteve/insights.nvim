-- TESTS/imports_edges_spec.lua -- import scans on sources and at moments the other import specs do not cover: strings
-- that look like imports, a `:cd` or a saved file during the scan, a project below a folder of the ignore list.
--
-- No ripgrep runs here: `vim.fn.executable` is replaced as in imports_report_spec.

return function(H)
  local imports = require("insights.imports")
  local index = require("insights.imports.index")
  local config = require("insights.config")
  local langs = require("insights.imports.langs")
  config.setup({ imports = { output_file = "" } })

  ---@param lang string
  ---@param lines string[]
  ---@return string  "module:name:line" of every hit, sorted
  local function scan(lang, lines)
    local out = {}
    for _, h in ipairs(langs.registry[lang].scan_source(table.concat(lines, "\n"))) do
      out[#out + 1] = ("%s:%s:%d"):format(h.module, h.name or "-", h.lnum)
    end
    table.sort(out)
    return table.concat(out, " | ")
  end

  local dir, cleanup = H.fixture("imports-edges")
  dir = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))
  local before = vim.fn.getcwd()
  local real_executable = vim.fn.executable

  ---@param rel string
  ---@param lines string[]
  local function write(rel, lines)
    local path = dir .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
  end

  ---The async scan; `during` runs right after it was started.
  ---@param during fun()|nil
  ---@return ImportData
  local function scan_async(during)
    local data
    imports.scan_cwd_async(function(d)
      data = d
    end)
    if during then
      during()
    end
    H.ok(
      vim.wait(5000, function()
        return data ~= nil
      end, 5),
      "the scan ends"
    )
    return data
  end

  local ok_body, err_body = pcall(function()
    vim.fn.executable = function()
      return 0
    end

    -- A module name is on one line and is not what follows a string that says "import".
    H.eq(
      scan("javascript", { 'const kinds = ["import", "x"]', 'k = "import"', 'const b = "y"' }),
      "",
      "JS: the string `import` is no import"
    )
    H.eq(scan("go", { "package x", 'const a = "the import "', 'const b = "y"' }), "", "Go: neither")
    H.eq(
      scan("c", { "#include <", "int x; y->z;", "#include <a.h>" }),
      "a.h:-:3",
      "C: an unfinished include does not run into the next lines"
    )

    -- No semicolons: a side-effect import must not swallow the import after it.
    H.eq(
      scan("javascript", { 'import "a.css"', 'import x from "b"', 'import { y } from "c"' }),
      "a.css:-:1 | b:x:2 | c:y:3",
      "JS: each import has its own name and line"
    )

    -- Go: comments inside the import block.
    local grouped = scan("go", {
      "import (",
      '  "fmt" // printing (and more)',
      '  // "old/pkg"',
      '  /* "older/pkg" ) */',
      '  "os"',
      ")",
    })
    H.eq(
      grouped,
      "fmt:-:2 | os:-:5",
      "Go: a bracket in a comment does not end the block, and what is commented out is not imported"
    )

    -- `:cd` while the scan runs.
    write("one/a.lua", { 'local x = require("mod.x")' })
    write("two/b.lua", { "return 1" })
    vim.fn.chdir(dir .. "/one")
    index.forget()
    local real_schedule = vim.schedule
    for i = 1, 60 do
      write(("one/many/f%02d.lua"):format(i), { 'require("mod.many")' })
    end
    vim.schedule = function(fn) -- between two chunks
      vim.schedule = real_schedule
      vim.fn.chdir(dir .. "/two")
      real_schedule(fn)
    end
    local ok_scan, moved = pcall(scan_async)
    vim.schedule = real_schedule
    H.ok(ok_scan, tostring(moved))
    for _, e in ipairs(moved.entries) do
      if vim.fn.filereadable(e.filename) ~= 1 then
        error("the report names a file that cannot be opened from here: " .. e.filename)
      end
    end
    vim.fn.chdir(dir .. "/one")
    local left = index.get()
    H.ok(
      not left or not left.data.entries[1].filename:find("^/"),
      "the index has paths relative to its project, or nothing"
    )

    -- Another window, with a directory of its own, is entered while the scan runs: the report is about the project
    -- it was asked for, in the names of the window it was asked in.
    write("two/f.lua", { 'local gone = require("mod.gone")' })
    write("one/f.lua", { 'local gone = require("mod.gone")', "return gone" })
    write("one/g.lua", { 'local left = require("mod.left")' })
    index.forget()
    local asked = vim.api.nvim_get_current_win()
    vim.cmd("split")
    vim.cmd.lcd(vim.fn.fnameescape(dir .. "/two"))
    local other = vim.api.nvim_get_current_win()
    vim.api.nvim_set_current_win(asked)
    local ok_other, other_err = pcall(function()
      H.eq(vim.fs.normalize(vim.fn.getcwd()), dir .. "/one", "asked in the one project")
      vim.schedule = function(fn)
        vim.schedule = real_schedule
        vim.api.nvim_set_current_win(other)
        real_schedule(fn)
      end
      local ok_there, there = pcall(scan_async)
      vim.schedule = real_schedule
      H.ok(ok_there, tostring(there))
      H.eq(vim.fs.normalize(vim.fn.getcwd()), dir .. "/two", "answered in the other one")
      for _, e in ipairs(there.entries) do
        H.falsy(e.filename:find("^/"), "the names are relative to the project: " .. e.filename)
      end
      H.contains(imports.build_report(there, {})[1], "Imports — one", "the title names it")
      H.contains(imports.build_reverse_report(there, "mod.x")[1], "(one)", "of the reverse one too")
      local unused = table.concat(imports.build_unused_report(there, {}), "\n")
      H.contains(unused, "Unused — one", "and of the unused one")
      H.contains(unused, "g.lua:1", "which reads the files of that project")
      H.excludes(unused, "f.lua", "not the ones of the same name in the other")
      H.ok(index.get(dir .. "/one"), "the scan is remembered for the project")
    end)
    vim.schedule = real_schedule
    vim.api.nvim_win_close(other, true)
    if not ok_other then
      error(other_err, 0)
    end

    -- A file saved while the scan runs may have been read before.
    index.forget()
    scan_async(function() end)
    H.eq(index.get().stale, false, "a scan nothing happened to is fresh")
    for _, warm in ipairs({ true, false }) do
      if not warm then
        index.forget()
      end
      local real = vim.schedule
      vim.schedule = function(fn)
        vim.schedule = real
        vim.api.nvim_exec_autocmds("BufWritePost", {})
        real(fn)
      end
      local ok_write, write_err = pcall(scan_async)
      vim.schedule = real
      H.ok(ok_write, tostring(write_err))
      H.eq(index.get().stale, true, "a write during the scan leaves it stale")
    end

    -- `unused`: the bound name inside the module string, or as a part of another name, is no use of it.
    write("three/a.lua", {
      'local config = require("x.config")',
      'local foo = require("y")',
      'local used = require("z.used")',
      "local foo_bar = 1",
      "return used, foo_bar",
    })
    write("three/b.js", { 'import $ from "jquery"', "$('p')" })
    write("three/c.py", { "import os.path", "print(os.path.join('a'))" })
    vim.fn.chdir(dir .. "/three")
    local report = table.concat(imports.build_unused_report(imports.scan_cwd(), {}), "\n")
    H.contains(report, "x.config", "a name that only its own module string repeats is unused")
    H.contains(report, "a.lua:2", "so is one that is only the beginning of another name")
    H.excludes(report, "z.used", "a used one is not reported")
    H.excludes(report, "jquery", "nor is a name with a $")
    H.excludes(report, "c.py", "nor a dotted Python import")

    -- The ignore list is about folders in the project, not about where the project lies.
    write("build/proj/lua/m.lua", { 'local t = { a = require("mod.x") }', "function t.go() end" })
    write("build/proj/build/gen.lua", { 'local g = { a = require("mod.generated") }' })
    vim.fn.chdir(dir .. "/build/proj")
    local below = imports.scan_cwd()
    H.eq(#below.entries, 1, "a project below `build` is scanned, its own `build` is not")
    if vim.treesitter.language.add("lua") then
      for _, name in ipairs({ "ts_lua", "ts_lua_strings", "ts_lua_tables" }) do
        local found = require("insights.symbols." .. name).scan_cwd()
        H.ok(#found > 0, name .. " finds something in it")
        for _, m in ipairs(found) do
          H.excludes(m.filename, "gen.lua", name .. " leaves out the generated file")
        end
      end
    end

    -- A layout engine that is killed (out of memory on a large graph) with the image of the last run still there.
    local graph = require("insights.imports.graph")
    local real_system, real_available = vim.system, graph.available
    write("graph.png", { "old" })
    local png, graph_err
    vim.system = function(_, _, cb)
      cb({ code = 0, signal = 9, stdout = "", stderr = "" })
    end
    graph.available = function()
      return true
    end
    local ok_graph, raised = pcall(
      graph.render,
      "digraph {}",
      dir .. "/graph.png",
      "dot",
      function(p, e)
        png, graph_err = p, e
      end
    )
    vim.system, graph.available = real_system, real_available
    H.ok(ok_graph, tostring(raised))
    vim.wait(1000, function()
      return png ~= nil or graph_err ~= nil
    end, 5)
    H.eq(png, nil, "a killed layout does not hand out the old image")
    H.contains(graph_err or "", "signal 9", "but says what happened")
  end)

  vim.fn.executable = real_executable
  vim.fn.chdir(before)
  config.setup({})
  index.forget()
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
