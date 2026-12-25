# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in insights.nvim and where to read
more. How to use the commands is in [commands.md](commands.md).

- [Terms of this plugin](#terms-of-this-plugin)
- [Concepts](#concepts)
- [Neovim](#neovim)
- [Tools and libraries](#tools-and-libraries)

## Terms of this plugin

| Term | Meaning here | More |
| --- | --- | --- |
| **Symbol index** | The list of functions, methods and similar definitions of a project, found by ripgrep patterns (or Tree-sitter for Lua, if configured) and shown in a picker. | [commands.md](commands.md#symbol-index) |
| **Symbol type** | The label of a symbol: `local`, `global`, `module`, `method`, `anonymous`, `exported`, `unknown`, plus `table` and `string` from the Lua-only Tree-sitter scans. | [commands.md](commands.md#symbol-types) |
| **Scope** | What `:Insights symbols` looks at: `cwd` (the working directory, the default unless `symbols.default_scope` says otherwise) or `buffer` (the current file). | [commands.md](commands.md#symbol-index) |
| **Symbol cache** | The stored symbol index of a working directory. It is rebuilt when its time to live has passed or an indexed file has changed. | [commands.md](commands.md#symbol-cache) |
| **Metrics (`L1` to `L5`, `W1` to `W5`)** | The line and word columns of the report for Lua files. Lines: `L1` with code, `L2` with a comment, `L3` non-blank without annotation, `L4` annotation, `L5` blank. The word columns are named in the report header. | [commands.md](commands.md#code-metrics) |
| **Annotation** | In the metrics report: a comment that starts with `---@` (a LuaLS type annotation). Not the same as an annotation comment. | [commands.md](commands.md#code-metrics) |
| **Annotation comment** | A comment with a keyword such as `TODO`, `FIX` or `HACK`, listed by `:Insights todos` and coloured in the buffer. | [commands.md](commands.md#todos) |
| **Keyword, alias, category** | The words that mark an annotation comment. An alias stands for its keyword (`BUG` means `FIX`); the category decides the colour. | [configuration.md](configuration.md) |
| **Documentation ratio** | Comment lines plus annotation lines, divided by all lines. An annotation line is also a comment line, so it counts twice. | [commands.md](commands.md#code-metrics) |
| **Magic number** | A number written straight into a call such as `vim.defer_fn` or `timeout = N`. A candidate to check, not a verdict. | [commands.md](commands.md#code-smells) |
| **Hardcoded constant** | A module-level constant that describes behaviour (timeout, limit, width, ...) and that no config file of the project mentions. | [commands.md](commands.md#code-smells) |
| **Extern** (`(extern)`) | An imported module for which the project has no source file. The rule differs per language. | [commands.md](commands.md#imports) |
| **Import group** | A named list of module prefixes from `imports.groups`, usable as a filter. | [configuration.md](configuration.md) |
| **Reverse view** | `:Insights imports reverse <module>`: the files that import a module. | [commands.md](commands.md#reverse-view) |
| **Unused import** | A bound name that never appears again in its file. A text count, so false positives are possible. | [commands.md](commands.md#unused-imports) |
| **Unimported** | A component tag used in a JSX-like file without an import or a local definition. | [commands.md](commands.md#unimported) |
| **Import index** (cold, stale) | The last full import scan, kept in memory for hover and lookups. Cold: nothing scanned yet. Stale: a file was written since. | [hover.md](hover.md) |
| **Design pattern, confidence** | `:Insights patterns` lists patterns (debounce, state machine, ...) per module with a confidence from 0 to 1; under 0.6 it is a guess, marked `?`. `own` is hand-built, `lib` uses the lib.nvim module. | [commands.md](commands.md#patterns) |
| **Conflict** | A file git reports as unmerged. The list goes to the quickfix list. | [commands.md](commands.md#conflicts) |
| **Dev server** | A server such as `npm run dev` started in a Neovim terminal. Only those are tracked, and can be killed when Neovim exits. | [automatic-triggers.md](automatic-triggers.md#how-the-dev-server-tracking-works) |
| **Engine** | The tool behind a job: `compress.engine` (tar, zip, PowerShell) or `imports.engine` (Tree-sitter or ripgrep, Lua only). | [configuration.md](configuration.md) |

## Concepts

| Term | Meaning here | More |
| --- | --- | --- |
| **Headless** | Neovim without a user interface; `scripts/insights.lua` runs the analyses that way for CI and hooks. | [cli.md](cli.md) |
| **Exit code, `--strict`** | What the command-line script returns; with `--strict`, findings make it exit 1. | [cli.md](cli.md#exit-codes) |
| **Hard / optional dependency** | Hard: lib.nvim, ripgrep and, by default, ui.nvim. Optional ones add one feature each. | [installation.md](installation.md#requirements) |

## Neovim

| Term | Meaning here | More |
| --- | --- | --- |
| **Scratch buffer** | A read-only buffer for a report, closed with `q`; `gf` jumps to a `path:line` in it. | [configuration.md](configuration.md) |
| **Picker** | A searchable list: telescope.nvim, fzf-lua or, for todos, also snacks.nvim. | [commands.md](commands.md#picker-output) |
| **Quickfix list** | Neovim's list of positions in files; conflicts and `todos qf` fill it. | [`:help quickfix`](https://neovim.io/doc/user/quickfix/) |
| **Tree-sitter** | Incremental parser giving a syntax tree; used for Lua symbols, `require` calls and comment detection. | [tree-sitter.github.io](https://tree-sitter.github.io/tree-sitter/) |
| **Health check** | `:checkhealth insights`: reports tools, dependencies and configuration. | [health.md](health.md) |

## Tools and libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **ripgrep** (`rg`) | Recursive text search; required for the symbol index and the todo report. | [ripgrep](https://github.com/BurntSushi/ripgrep) |
| **Graphviz** (`dot`) | Lays out the dependency graph of `:Insights imports graph`; optional. | [Graphviz](https://graphviz.org/) |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Its `ui.kit` draws the dev-server question, the cache build question and the `?` key list of report buffers. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **hover.nvim** | Shows in its float who imports the module under the cursor. | [hover.md](hover.md) |
| **images.nvim** | Shows the import graph inside the editor. | [images.nvim](https://github.com/WKDSteve/images.nvim) |
| **pdfport.nvim** | Writes the metrics report as a PDF. | [pdfport.nvim](https://github.com/WKDSteve/pdfport.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
