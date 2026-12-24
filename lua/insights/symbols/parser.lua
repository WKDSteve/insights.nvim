---@module 'insights.symbols.parser'
---@brief Parse ripgrep --vimgrep output into SymbolEntry objects.
local M = {}

local patterns_mod = require("insights.symbols.patterns")

---@internal
---Parse a single `filename:line:col:text` line from rg --vimgrep.
---Returns nil on malformed input.
---@param line string
---@return { filename:string, lnum:integer, col:integer, text:string }|nil
local function parse_vimgrep_line(line)
  if type(line) ~= "string" or line == "" then
    return nil
  end
  -- The filename ends at the first `:<line>:<column>:`, not at the first
  -- colon: a Windows drive letter has one of its own ("E:/repos/x.lua:12:5:text"),
  -- and elsewhere a file name may. Reading up to the first colon dropped every
  -- hit in such a file, silently, because `M.parse` only counts its errors:
  -- `:Insights symbols` once found nothing at all on Windows.
  local filename, lnum, col, text = line:match("^(.-):(%d+):(%d+):(.*)$")
  if not filename or filename == "" then
    return nil
  end
  return { filename = filename, lnum = tonumber(lnum), col = tonumber(col), text = vim.trim(text) }
end

---@internal
---Extract function name from matched text.
---@param text     string
---@param language string
---@return string|nil
local function extract_name(text, language)
  if language == "lua" then
    return text:match("function%s+([A-Za-z_][A-Za-z0-9_.]*)")
      or text:match("([A-Za-z_][A-Za-z0-9_.]*)%s*=%s*function")
  end
  if language == "python" then
    return text:match("def%s+([A-Za-z_][A-Za-z0-9_]*)")
  end
  if language == "javascript" or language == "typescript" then
    return text:match("function%s+([A-Za-z_$][A-Za-z0-9_$]*)")
      or text:match("const%s+([A-Za-z_$][A-Za-z0-9_$]*)%s*=")
      or text:match("([A-Za-z_$][A-Za-z0-9_$]*)%s*%(")
  end
  if language == "go" then
    return text:match("func%s+%(.-%)%s+([A-Za-z_][A-Za-z0-9_]*)")
      or text:match("func%s+([A-Za-z_][A-Za-z0-9_]*)")
  end
  if language == "rust" then
    return text:match("fn%s+([A-Za-z_][A-Za-z0-9_]*)")
  end
  if language == "c" or language == "cpp" then
    return text:match("([A-Za-z_][A-Za-z0-9_]*)%s*%(")
  end
  if language == "java" then
    return text:match("[%s%w]+%s+([A-Za-z_][A-Za-z0-9_]*)%s*%(")
  end
  if language == "ruby" then
    return text:match("def%s+([A-Za-z_][A-Za-z0-9_?!]*)")
  end
  if language == "php" then
    return text:match("function%s+([A-Za-z_][A-Za-z0-9_]*)")
  end
  return nil
end

---@internal
---Extract a cleaned signature like `foo(x, y)` from matched text.
---@param text string
---@param name string
---@return string
local function extract_signature(text, name)
  local name_pos = text:find(name, 1, true)
  if not name_pos then
    return name .. "()"
  end
  local ps = text:find("%(", name_pos)
  if not ps then
    return name .. "()"
  end
  local depth, pe = 1, nil
  for i = ps + 1, #text do
    local c = text:sub(i, i)
    if c == "(" then
      depth = depth + 1
    elseif c == ")" then
      depth = depth - 1
      if depth == 0 then
        pe = i
        break
      end
    end
  end
  if not pe then
    return name .. "(...)"
  end
  local params = vim.trim(text:sub(ps + 1, pe - 1))
  if vim.fn.strchars(params) > 40 then
    params = vim.fn.strcharpart(params, 0, 37) .. "..."
  end
  return name .. "(" .. params .. ")"
end

---Parse rg output lines into structured entries.
---@param lines              string[]
---@param enabled_languages  table<string, boolean>
---@return table[] entries
---@return string[] errors One line per rg line that could not be read.
function M.parse(lines, enabled_languages)
  if type(lines) ~= "table" then
    return {}, { "expected table of strings" }
  end

  local entries, errors = {}, {}

  for i, line in ipairs(lines) do
    local rg = parse_vimgrep_line(line)
    if rg then
      local lang = patterns_mod.detect_language(rg.filename)
      if lang and enabled_languages[lang] then
        local name = extract_name(rg.text, lang)
        if name then
          entries[#entries + 1] = {
            filename = rg.filename,
            lnum = rg.lnum,
            col = rg.col,
            text = rg.text,
            name = name,
            func_type = patterns_mod.infer_func_type(rg.text, lang),
            language = lang,
            signature = extract_signature(rg.text, name),
          }
        else
          errors[#errors + 1] = string.format("line %d: no name extracted: %s", i, line)
        end
      end
    else
      errors[#errors + 1] = string.format("line %d: parse failed: %s", i, line)
    end
  end

  return entries, errors
end

return M
