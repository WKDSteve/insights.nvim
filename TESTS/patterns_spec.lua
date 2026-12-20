-- TESTS/patterns_spec.lua — insights.patterns: the table of design patterns per module, shown from the findings of
-- lib.nvim.patterns.detect (confidence taken over, never re-rated; a weak finding is marked, not left out), the CLI
-- command `patterns`, and the scan in a child Neovim that does not block the editor.
-- luacheck: ignore 122

return function(H)
  local ok = H.ok

  local function eq(a, b, msg)
    if not vim.deep_equal(a, b) then
      error(("FAIL %s: expected %s, got %s"):format(msg or "", vim.inspect(b), vim.inspect(a)), 2)
    end
  end

  local patterns = require("insights.patterns")
  local dir, cleanup = H.fixture("patterns")
  local cwd = vim.fn.getcwd()

  local function write(rel, lines)
    local path = dir .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
  end

  -- a registry built by hand (certain), one that uses lib.nvim, and a weak one: bare { from, to } rows
  write("lua/proj/reg.lua", {
    "local M = {}",
    "local handlers = {}",
    "function M.register(name, fn)",
    "  handlers[name] = fn",
    "end",
    "function M.get(name)",
    "  return handlers[name]",
    "end",
    "return M",
  })
  write("lua/proj/uselib.lua", { 'local reg = require("lib.nvim.registry")', "return reg" })
  write("lua/proj/edges/init.lua", {
    "local edges = {",
    '  a = { from = "x", to = "y" },',
    '  b = { from = "y", to = "z" },',
    "}",
    "return edges",
  })

  local has_detect = pcall(require, "lib.nvim.patterns.detect")

  local done, e = pcall(function()
    -- module_of ------------------------------------------------------------------------------------
    eq(patterns.module_of("lua/insights/cli.lua"), "insights.cli")
    eq(patterns.module_of("lua/insights/ui/init.lua"), "insights.ui")
    eq(patterns.module_of("lua/insights/init.lua"), "insights")
    eq(patterns.module_of("plugin/x.lua"), "plugin.x", "a file outside lua/ keeps its path")

    -- rows: sorted, confidence untouched, weak ones marked and kept ---------------------------------
    local rows = patterns.rows({
      { path = "lua/b.lua", line = 2, pattern = "memoize", confidence = 0.59, uses_lib = false },
      {
        path = "lua/a.lua",
        line = 9,
        pattern = "registry",
        confidence = 0.6,
        uses_lib = true,
        module = "lib.nvim.registry",
      },
      {
        path = "lua/a.lua",
        line = 3,
        pattern = "debounce",
        confidence = 0.9,
        uses_lib = false,
        variant = "trailing",
      },
    })
    eq(#rows, 3, "nothing is left out")
    eq(rows[1].module, "a")
    eq(rows[1].line, 3, "by module, then line")
    eq(rows[3].module, "b")
    eq(rows[3].confidence, 0.59, "the confidence is taken over as it is")
    ok(rows[3].low, "0.59 is under 0.6: marked")
    ok(not rows[2].low, "0.6 itself is not low")
    eq(rows[2].lib_module, "lib.nvim.registry")

    -- format_lines ----------------------------------------------------------------------------------
    local lines = patterns.format_lines(rows, "/root", false)
    eq(lines[1], "=== Patterns ===")
    H.contains(lines[3], "3 findings in 2 modules, 2 built by hand, 1 under 0.6", "the summary")
    H.contains(lines[5], "Location", "the header")
    H.contains(lines[6], "lua/a.lua:3", "the location comes first, so gf follows it")
    H.contains(lines[6], "debounce (trailing)", "the variant")
    H.contains(lines[8], "0.59 ?", "a weak finding carries the mark")
    H.contains(lines[7], "lib", "the source")
    local abs = patterns.format_lines(rows, "/root", true)
    H.contains(
      abs[6],
      "/root/lua/a.lua:3",
      "absolute locations when the root is not the working directory"
    )

    -- parse_json ------------------------------------------------------------------------------------
    local parsed = assert(patterns.parse_json(vim.json.encode({
      items = {
        {
          module = "m",
          pattern = "registry",
          file = "lua/m.lua",
          line = 4,
          confidence = 0.5,
          uses_lib = false,
          low = true,
        },
      },
    })))
    eq(parsed[1].module, "m")
    ok(parsed[1].low, "low travels through the JSON")
    local bad, err = patterns.parse_json("not json")
    ok(bad == nil and err, "garbage is an error, not a throw")

    -- scan_async: returns at once; the rows come later on the main loop -------------------------------
    local result
    local handle = patterns.scan_async(
      dir,
      function(r, er)
        result = { rows = r, err = er }
      end,
      {
        cmd = {
          vim.v.progpath,
          "--headless",
          "-u",
          "NONE",
          "-c",
          "lua io.write(vim.json.encode({items={{module='m',pattern='p',file='f',line=1,confidence=0.9,uses_lib=false}}}))",
          "-c",
          "qa!",
        },
      }
    )
    ok(handle, "a handle is returned")
    ok(result == nil, "scan_async returned before the scan finished")
    vim.wait(20000, function()
      return result ~= nil
    end, 20)
    ok(result and result.rows and #result.rows == 1, "the rows arrive: " .. vim.inspect(result))
    -- a failing child hands the error over
    result = nil
    patterns.scan_async(dir, function(r, er)
      result = { rows = r, err = er }
    end, { cmd = { vim.v.progpath, "--headless", "-u", "NONE", "-c", "cquit 3" } })
    vim.wait(20000, function()
      return result ~= nil
    end, 20)
    ok(result and result.rows == nil and result.err, "a failed scan reports its error")

    -- run: shows the table in the scratch view, after the scan ---------------------------------------
    local shown
    local real_scratch = package.loaded["insights.ui.scratch"]
    package.loaded["insights.ui.scratch"] = {
      open = function(l, t)
        shown = { lines = l, title = t }
        return 1
      end,
    }
    local run_ok, run_err = pcall(function()
      local json = vim.json.encode({
        items = {
          {
            module = "m",
            pattern = "registry",
            file = "lua/m.lua",
            line = 4,
            confidence = 0.5,
            uses_lib = false,
            low = true,
          },
        },
      })
      patterns.run({
        root = dir,
        cmd = {
          vim.v.progpath,
          "--headless",
          "-u",
          "NONE",
          "-c",
          "lua io.write(" .. vim.inspect(json) .. ")",
          "-c",
          "qa!",
        },
      })
      ok(shown == nil, "run does not wait for the scan")
      vim.wait(20000, function()
        return shown ~= nil
      end, 20)
      ok(shown, "the view opens when the scan is done")
      H.contains(shown.title, "Patterns", "titled for the feature")
      H.contains(table.concat(shown.lines, "\n"), "0.50 ?", "the weak finding is shown, marked")
    end)
    package.loaded["insights.ui.scratch"] = real_scratch
    if not run_ok then
      error(run_err, 0)
    end

    -- the command line, on the fixture (needs lib.nvim with patterns.detect) ---------------------------
    if has_detect then
      local cli = require("insights.cli")
      local real_stdout = io.stdout
      local out = {}
      io.stdout = {
        write = function(_, ...)
          for _, v in ipairs({ ... }) do
            out[#out + 1] = tostring(v)
          end
        end,
      }
      local okr, code = pcall(cli.run, { "patterns", "--root=" .. dir, "--format=json" })
      io.stdout = real_stdout
      vim.fn.chdir(cwd)
      ok(okr, tostring(code))
      eq(code, 0)
      local doc = vim.json.decode(table.concat(out))
      eq(doc.command, "patterns")
      local by = {}
      for _, it in ipairs(doc.items) do
        by[it.module] = it
      end
      ok(
        by["proj.reg"] and by["proj.reg"].pattern == "registry",
        "the hand-built registry: " .. vim.inspect(doc.items)
      )
      eq(by["proj.reg"].uses_lib, false)
      eq(by["proj.reg"].file, "lua/proj/reg.lua")
      ok(
        by["proj.uselib"] and by["proj.uselib"].uses_lib,
        "the file that requires lib.nvim.registry"
      )
      eq(by["proj.uselib"].confidence, 1)
      ok(
        by["proj.edges"] and by["proj.edges"].low,
        "the weak finding is listed and flagged low, not hidden"
      )
      ok(by["proj.edges"].confidence < patterns.LOW, "its confidence is the detector's own")
    end
  end)

  cleanup()
  vim.fn.chdir(cwd)
  if not done then
    error(e, 0)
  end
end
