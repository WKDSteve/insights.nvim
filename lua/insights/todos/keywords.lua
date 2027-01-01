---@module 'insights.todos.keywords'
--- The shipped keyword table and colour categories for `insights.todos`.
---
--- These came out of a host config (`config/todo_comments/keywords/init.lua`
--- and `colors/strong.lua`) that had been feeding them to todo-comments.nvim.
--- The table is the *data* half of that plugin -- which words are annotations,
--- which alias which, what colour class each belongs to -- and it was always
--- the user's own. It ships here as the default so a host that never touches
--- `todos.keywords` gets the same set, and one that does only has to state the
--- difference: `keywords = { FOO = { color = "info" }, HACK = false }` adds one
--- and drops one, everything else stays.
---
--- A colour category is a list of *candidates*, tried in order: a highlight
--- group name is used if that group defines a foreground in the active theme,
--- a `#rrggbb` literal is used as-is. So `{ "DiagnosticError", "ErrorMsg",
--- "#f7768e" }` follows the theme where the theme has an opinion and falls
--- back to a fixed red where it does not.

local M = {}

--- An icon by its Material Design codepoint (`md_bug`, `md_check`, ...), or ""
--- where no Nerd Font is declared: the sign is the keyword's first letter then.
--- Written as a number on purpose. As characters these had turned into plain
--- spaces in an edit, and nothing said so.
---@param hex string
---@return string
local function glyph(hex)
  return require("lib.nvim.ui.nerd_font").glyph(hex, "")
end

---@class Insights.Todos.Keyword
---@field icon? string     Sign-column glyph; at most two display cells, else the first letter is used.
---@field color? string    Category name in `todos.colors`; missing = "default".
---@field alt? string[]    Aliases recognised as this keyword.

---@type table<string, Insights.Todos.Keyword>
M.KEYWORDS = {
  FIX = { icon = glyph("F00E4"), color = "error", alt = { "FIXME", "BUG", "FIXIT", "ISSUE" } },
  INFO = { icon = glyph("F02FC"), color = "info" },
  DEBUG = { icon = glyph("F018D"), color = "hint" },
  TODO = { icon = glyph("F012C"), color = "info" },
  ROADMAP = { icon = glyph("F034D"), color = "info" },
  AUDIT = {
    icon = glyph("F0349"),
    color = "audit",
    alt = { "VERIFY", "REVIEW", "DOUBLECHECK", "QC", "CHECK", "CHECKIT", "RECHECK", "VALIDATE" },
  },
  HACK = { icon = glyph("F0238"), color = "warning" },
  WARN = { icon = glyph("F0026"), color = "warning", alt = { "WARNING", "XXX" } },
  PERF = { icon = glyph("F04C5"), alt = { "OPTIM", "PERFORMANCE", "OPTIMIZE" } },
  NOTE = { icon = glyph("F039A"), color = "hint" },
  TEST = { icon = "⏲ ", color = "test", alt = { "TESTING", "PASSED", "FAILED" } },
  EXP = { icon = "🔬", color = "test", alt = { "EXPERIMENT", "EXPERIMENTAL" } },
  REF = {
    icon = glyph("F0068"),
    color = "hint",
    alt = { "REFACTOR", "REWRITE", "CLEANUP", "IMPROVE", "RESTRUCTURE" },
  },
  ADD = {
    icon = glyph("F0415"),
    color = "info",
    alt = { "EXT", "NEXT", "FUTURE", "ENHANCE", "HOOK" },
  },
  FEAT = { icon = glyph("F04CE"), color = "info", alt = { "FEATURE" } },
  WATCH = {
    icon = glyph("F0208"),
    color = "warning",
    alt = { "MONITOR", "OBSERVE", "TRACK", "INSPECT", "SURVEILLANCE" },
  },
  REMOVE = { icon = glyph("F01B4"), color = "warning", alt = { "DELETE", "DEL", "UNUSED" } },
  DEVONLY = { icon = glyph("F05B7"), color = "hint", alt = { "TEMP", "DEV", "WIP" } },
}

--- Colour candidates per category, best first. See the module doc-comment
--- for how a candidate is chosen.
---@type table<string, string[]>
M.COLORS = {
  error = { "DiagnosticError", "ErrorMsg", "#f7768e" },
  warning = { "DiagnosticWarn", "WarningMsg", "#ff9e64" },
  info = { "DiagnosticInfo", "#7aa2f7" },
  hint = { "DiagnosticHint", "#1abc9c" },
  default = { "Identifier", "#bb9af7" },
  test = { "Identifier", "#9ece6a" },
  audit = { "DiagnosticHint", "Type", "#00BFA5" },
}

return M
