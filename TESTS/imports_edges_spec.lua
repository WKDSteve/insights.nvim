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
  dir = vim.fn.fnamemodify(dir, ":p"):gsub("/$", "")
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
      grouped:gsub(":%d+", ""), -- the lines: see imports_langs_detail_spec
      "fmt:- | os:-",
      "Go: a bracket in a comment does not end the block, and what is commented out is not imported"
    )
    -- NEXT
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
