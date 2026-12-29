# Commands

## Unified command

```
:Insights <subcommand> [args]
```

Tab-completion works at every level. Built via `lib.nvim.bindings.usercmd.composer`:
the route tree in `lua/insights/bindings/usrcmds.lua` drives dispatch
and `<Tab>` completion from one source, forwarding to the same handler
functions as before (byte-for-byte unchanged dispatch/parsing). Two
user-visible changes from this: an unknown subcommand now reports composer's
own "unknown subcommand" usage block (every registered command, one per
line) instead of the old one-line hint; and `metrics`' flags only complete
once you've typed the leading `--` (previously offered alongside directory
names at every position).

### Symbol index

```vim
:Insights symbols                       " symbols.default_scope (cwd), best available picker
:Insights symbols cwd                   " explicit cwd scope
:Insights symbols buffer                " current buffer only
:Insights symbols telescope             " force telescope
:Insights symbols fzf                   " force fzf-lua
:Insights symbols scratch               " scratch buffer (no picker needed)
:Insights symbols cwd telescope         " scope + picker
:Insights symbols rebuild               " force cache rebuild, then open picker

" Lua-specific Tree-sitter scanners (tables and string literals)
:Insights symbols buffer tables         " Lua table definitions in current buffer
:Insights symbols cwd tables            " Lua table definitions across cwd
:Insights symbols buffer strings        " Lua string literals in current buffer
:Insights symbols cwd strings           " Lua string literals across cwd
:Insights symbols buffer functions      " Lua functions (explicit; same as default for Lua)
```

The `[type]` argument selects the symbol kind:

| Type | Scanner | What is found |
|------|---------|---------------|
| `functions` | rg + optional TS | function declarations and assignments (default) |
| `tables` | Tree-sitter | table constructor assignments, dot-index paths, table fields |
| `strings` | Tree-sitter | unique string literals (useful for auditing magic strings, require paths, event names) |

`tables` and `strings` require a Tree-sitter `lua` parser (Neovim ships one; the
`nvim-treesitter` plugin is not needed).
Arguments can appear in any order. Without a scope, `symbols.default_scope`
decides (`cwd` unless configured). `rebuild` only affects `functions` in the
`cwd` scope: a buffer scan is not cached. So `rebuild` without a scope takes
`cwd` for `functions`.

In the picker:

| Key | Action |
|-----|--------|
| `<Enter>` | Jump to definition |
| the picker's keys for a split, a tab, the quickfix list | Open the entry there (telescope, fzf-lua) |
| `q` / `<Esc>` | Close (scratch buffer) |
| `gf` | Follow path:line in scratch buffer |

### Code metrics

```vim
:Insights metrics                        " full report for cwd
:Insights metrics /path/to/dir           " analyze a specific directory
:Insights metrics --ratios --deviations  " emphasize the ratio analysis
:Insights metrics --lua-only --no-top     " Lua only, skip top-N lists
:Insights metrics --misc-only --misc-detailed  " only docs (md/txt/json)
:Insights metrics --numbers-only /path   " raw counts, no percentages
:Insights metrics --current              " analyze the current buffer only
```

Without an argument the current working directory is analyzed. Pass a directory
to analyze it instead (tab-completion suggests directories and flags) — useful
when the editor's cwd differs from the project you want to measure. The report
is also written to `metrics.output_file` (default:
`{state}/insights/metrics.md`) — ending it in `.pdf` instead writes a PDF via
[pdfport.nvim](https://github.com/WKDSteve/pdfport.nvim) (optional
dependency, needs pandoc + a PDF engine) rather than plain text.

The files are listed and read in the background, a slice at a time, so the
editor stays usable; a progress indicator shows how far it is
(`metrics.progress_style`). The report opens in the window it was asked from,
or below it while you are typing there. When that window shows something else by
then, a message names the buffer to open instead. `:Insights metrics --stop` ends a running analysis: no report
opens and `metrics.output_file` is left as it was. A new `:Insights metrics`
replaces one that is still running. A whole drive (`:Insights metrics C:/`) can
take many minutes.

The report contains:

| Section | Content |
|---------|---------|
| **Total / Folder / File tables** | Lines (`L1` code, `L2` comments, `L3` no-annotations, `L4` annotations, `L5` blank) and words (`W1`–`W5`), each as count and/or percentage |
| **Folder ratios** | Comment %, annotation %, doc %, code %, avg lines/file, annotation-to-comment ratio — with deviations from the project's global averages |
| **Top-N lists** | Largest files by lines and by words; folders ranked by annotation ratio |
| **Ratio guidelines** | Heuristic healthy ranges for each ratio |
| **Documentation & config files** | Markdown / TXT / JSON file, line, and word counts (summary + optional per-file detail) |

Behavior is configurable both per-invocation (flags) and globally (`metrics.*`
in `setup()`): analysis scope (`analyze_lua`, `analyze_misc`), which sections
appear (`show_file_tables`, `show_folder_tables`, `show_total_summary`,
`show_ratios`, `show_deviations`, `show_top_lists`, `show_misc_detailed`),
display (`percent_mode` = `both`/`percent`/`numbers`, `reverse_order`, `top_n`,
`col_width`), and `exclude_type_files` (leaves `@types` folders and `@types.lua`
files out of the whole Lua part while ratios are shown).

Folders named `.git`, `node_modules`, `.cache`, `docs` or `debuglog` below the
analyzed directory are skipped, for Lua and documentation files alike.

Flags: `--ratios`/`--no-ratios`, `--deviations`/`--no-deviations`, `--lua-only`,
`--misc-only`, `--no-misc`, `--misc-detailed`, `--no-top`,
`--top-files-lines-only`, `--top-files-words-only`, `--percent-only`,
`--numbers-only`, `--reverse`/`--no-reverse`, `--topn=N`, `--colwidth=N`,
`--file=PATH`, `--current`, `--stop`.

A file that cannot be read (`--file`, `--current`) is reported as an error: no
report is opened and `metrics.output_file` is left as it was. `--current` in a
buffer without a name only says so, and `--file=` without a value is an error.

### Code smells

```vim
:Insights smells                        " both scans, cwd
:Insights smells /path/to/dir           " analyze a specific directory
:Insights smells --magic-numbers-only   " skip the hardcoded-constants scan
:Insights smells --constants-only       " skip the magic-numbers scan
```

Two scans, distinct from `metrics`'s size/ratio analysis — candidates, not
verdicts, for both:

- **Magic numbers**: a number written straight into a call with no name to
  hold a config key against — `vim.defer_fn(fn, 3000)`, `vim.wait(500)`,
  `timer:start(N, N)`, `timeout = N`, `vim.o.columns * 0.N`,
  `vim.o.lines * 0.N`. A `defer`/`wait`/`timer` value of 50 or under is
  "get off the current tick", not a preference, and is never flagged.
- **Hardcoded constants**: a module-level `local NAME = VALUE` (an integer or a
  double-quoted string) whose name describes behaviour (timeout, delay, limit,
  width, count, …), where the name is `SCREAMING_CASE` or the value is a plain
  integer other than `0`/`1`,
  but which never made it into the project's own config surface (any file
  under `config/`/`@types/`, or named `*defaults*`/`config/init.lua`) —
  checked by name, with a leading underscore and a `default_` prefix
  stripped before the lookup.

Promoted from two throwaway Python scripts
(`docs/ROADMAP/tools/magic_numbers.py` / `hardcoded_constants.py` in
nvim-config) that walked every sibling `.nvim` repo at once; this scans one
project — the same `cwd`/directory scope `metrics` already uses.

### File tree

```vim
:Insights tree         " write project tree to configured output file
:Insights count        " count project files
:Insights clipboard    " copy tree file content to system clipboard
```

When part of the project cannot be read (`find` on Unix, `Get-ChildItem` on
Windows), the list is still written but reported as incomplete, with that
error; `count` says the same about its number. On Windows an error in a folder
that `tree.exclude_patterns` leaves out does not count.

The tree goes to `<tree.outdir>/<project>-tree.txt` (`tree.outfile_fmt`, the
project is the folder name of the cwd). A second project with the same folder
name does not overwrite it: it gets `<parent>-<project>-tree.txt`, and on a
further collision `<parent>-<project>-2-tree.txt`, `-3` and so on. Which project
folder has which name is kept in `.tree-names.json` in the outdir (names are
compared without regard to case on Windows and macOS, project folders on
Windows). A `<project>-tree.txt` that is there without an entry belongs to the
project that writes first. `clipboard` copies only the tree written for the
current project; without one it says so. With an `outfile_fmt` without `%s`
there is one file for all projects, and only the project that wrote it last can
copy it. Deleting `.tree-names.json` resets the names; each project then needs
`:Insights tree` again before `clipboard`.

### Buffer file info

```vim
:Insights fileinfo     " toggle fs.stat float for current buffer (only warns with fileinfo.enable = false)
```

### Symbol cache

```vim
:Insights cache build  " rebuild symbol cache for current cwd
:Insights cache info   " show cache statistics
:Insights cache clear  " delete cache for current cwd
```

### Compress

```vim
:Insights compress                " compress cwd with configured engine
:Insights compress /path/to/dir   " compress a specific directory
:Insights compress . ~/backups    " compress cwd, write to ~/backups/<name>-compressed/
```

Creates a `compressed/` sub-directory inside the target path (default), or
`<outdir>/<name>-compressed/` when an outdir is given (argument or
`compress.outdir`), and places the archive + `file-list.txt`
there. Where one of the two is there already, `:Insights compress` asks before it replaces them (default: No); without
a UI nothing is written; `:Insights! compress` replaces them unasked. A path that is no existing directory is refused. A blank in a path is written as `\ `; without it the line is one path only when the whole of it names a folder and its first word names none (`:Insights compress my dir`), otherwise it is read as `path outdir` or refused. A path that exists is taken as written (a `$` or `%` belongs to the name), otherwise `~`, `$VAR` and `%VAR%` are expanded. `.git` is left out automatically, at any depth and whether hidden or not; on
Windows other hidden files stay out as well.

| Engine | Produces | Platform |
|---|---|---|
| `tar` | `.tar.gz` | Unix/macOS |
| `zip` | `.zip` | Unix/macOS |
| `powershell` | `.zip` | Windows |
| `auto` (default) | tar on Unix, powershell on Windows | any |

### Imports

```vim
:Insights imports                  " all import/require calls, all languages
:Insights imports python           " only Python (aliases: py)
:Insights imports js fzf           " only JS/TS, opened in an fzf-lua picker
:Insights imports lib              " only group "lib" (config.imports.groups)
:Insights imports insights         " only modules under prefix "insights"
:Insights imports lib foo.bar      " multiple filters (OR-combined)
:Insights imports reverse insights.config   " every file that imports a module
:Insights imports unused           " bound names never referenced again
:Insights imports graph            " dependency graph as a PNG, shown via images.nvim
```

Scans source files in the cwd for import/require statements across **Lua,
Python, JavaScript/TypeScript, Go, Rust, and C/C++**, and opens a scratch
report (also written to `imports.output_file`) — or, with a trailing
`telescope`/`fzf` token, a picker over the occurrence list instead. The
report has two sections:

```
=== Imports — insights.nvim ===
total import/require calls : 153   unique modules : 61
  Lua       :  153 calls   (backend: treesitter)

--- Count ---
   23  [lua] insights.config
   20  [lua] insights.util.notify
    3  [lua] lib.nvim.fs.json               (extern)
   ...

--- Occurrences ---
lua/insights/metrics/init.lua:5   [lua] insights.util.notify   notify (.create)
lua/insights/metrics/init.lua:7   [lua] insights.config        config
...
```

- **Count**: each module with its occurrence count and language tag, sorted
  descending. Modules with no matching local source file are tagged
  `(extern)` (see the classification table below).
- **Occurrences**: every call as `path:line  [lang]  module  imported-name
  (.field)`. `gf` in the scratch buffer jumps to the `path:line`.

**Filters.** A filter token is either a module prefix (`lib` matches `lib`,
`lib.nvim`, `lib.usrcmds` — but not `mylib`; the same rule applies to `::`
paths for Rust), a named group from `imports.groups`, or a language id/alias
(`lua`, `python`/`py`, `javascript`/`js`/`ts`, `go`, `rust`/`rs`, `c`/`cpp`)
that scopes the report to just that language. Multiple filters of the same
kind are OR-combined; a language token plus a module filter combine with AND.
Tab-completion suggests group names, language ids, and the picker tokens.

**Detection backend.** Lua uses Tree-sitter by default — only genuine
`require("…")` calls in the AST are counted, so the word `require` inside
comments or string literals is ignored — falling back to a ripgrep line scan
when the Lua parser is unavailable (`imports.engine = "auto"|"treesitter"|
"ripgrep"`, Lua-only). The other five languages always use a regex/text scan
of the whole file (no Tree-sitter query implemented for them yet); it still
resolves grouped/multi-line syntax correctly — Go `import ( … )` blocks,
Python `from x import ( … )`, nested Rust `use a::{ … }`. The backend used
per language is shown in the report header.

**External classification** (`imports.classify_external`) is per language:

| Language | Local iff | External example |
|---|---|---|
| Lua | matching `lua/<path>.lua` or `<path>.lua`/`init.lua` under cwd | `vim`, `bit` |
| Python | relative import, or matching `<path>.py`/`__init__.py` | `os`, `typing` |
| JS/TS | relative/absolute specifier (`./x`, `/x`) | `react`, `@scope/pkg` |
| Go | matches (or is a subpackage of) `go.mod`'s `module` path | `fmt`, `github.com/…` |
| Rust | `crate::…` / `self::…` / `super::…` | any external crate |
| C/C++ | `#include "..."` (quotes) | `#include <...>` (angle brackets) |

The scan runs asynchronously so it never blocks the editor: file discovery
uses `rg --files-with-matches` (falling back to a plain extension glob when
ripgrep is unavailable), then reads + parses matched files in scheduled
chunks. The report opens when the scan completes.

**Go to definition.** Inside the scratch report, two extra keymaps resolve a
Lua import's required module to the file that defines it — *without*
executing `require(...)` — and reveal the definition of the accessed field
(non-Lua entries just notify that this isn't supported yet):

| Key  | Action |
|------|--------|
| `gd` | reveal the definition (jump in the current window, or a float — see `definition.view`) |
| `gp` | always reveal the definition in a floating preview |

On an **Occurrence** line (`module  name (.field)`) the jump lands on the
definition of that field — e.g. on `… insights.util.notify  notify (.create)`,
`gd` opens `notify.lua` at `function M.create(…)`. On a **Count** line it opens
the module file itself. Field location is Tree-sitter-accurate (it understands
`function M.f()`, `M.f = function`, `local f = …`, and table fields), with a
regex fallback when the Lua parser is unavailable. Module resolution searches
project-local `lua/` paths first, then the Neovim loader cache, `package.path`,
and the runtimepath. Configure the view, float border, and keys under
`imports.definition` (set a keymap to `false` to disable it).

#### Reverse view

```vim
:Insights imports reverse insights.config
```

Given a module, lists every file that imports it — the reverse lookup. Same
prefix-matching rule as the main filters. Opens a scratch buffer with
`path:line  [lang]  imported-name` per occurrence.

#### Unused imports

```vim
:Insights imports unused [filter/lang...]
```

Lists bound import names that never appear again in their file — a whole-word
textual count, not a reference analysis. False positives are possible
(re-exports via string, reflection, shadowed names); blank/wildcard bindings
(Go `_`, a bare `*`) are always skipped. Accepts the same language/module
filters as the main report.

#### Picker output

```vim
:Insights imports python telescope
:Insights imports fzf
```

A trailing `telescope`/`fzf` token opens a picker over the (filtered)
occurrence list instead of the scratch buffer — the scratch report's own
`output_file` is still written. Omit it (or pass `scratch`) for the default
scratch-buffer view.

#### Graph view

```vim
:Insights imports graph
:Insights imports python graph
```

A trailing `graph` token renders the same (filtered) import data as a
Graphviz dependency graph instead of a text report — every entry is already
an edge (`filename` imports `module`), just never drawn as one until now.
Nodes: importing files (filled blue), the project's own modules they import
(plain boxes) and, only with
`imports.graph.include_external = true` (default off — a real project
imports far more external modules than it has source files, and drawing
them turns the graph into noise instead of showing project structure),
external modules (dashed grey). Rendered to
`imports.graph.outdir`/`<project>-imports.png` via the Graphviz CLI
(`imports.graph.layout`, default `"dot"` — needs Graphviz installed, no
pure-Lua substitute exists for laying out a graph) and shown inline through
[images.nvim](https://github.com/WKDSteve/images.nvim) if installed,
else just reported as a file path to open manually.

Deliberately scoped to the dependency graph only — the only place in
insights.nvim where the data is already graph-shaped (an edge list).
Call-tree and symbol-distribution graphs (the original cross-plugin idea) don't exist as data anywhere else in this plugin;
`symbols` is a flat, uncorrelated list, and building that analysis from
scratch is a separate, much larger feature than rendering data insights.nvim
already collects.

### Conflicts

```vim
:Insights conflicts
```

Asks git (`git status --porcelain`) for files in the unmerged state and puts
them in the quickfix list, then `:copen`. git runs in the background; the
cursor goes into the list if you are still in the window you ran the command
from. Runs automatically on `VimEnter` — see
[Automatic triggers](automatic-triggers.md).

### Todos

```vim
:Insights todos                    " every annotation comment, in the configured picker
:Insights todos FIX AUDIT          " only these keywords (their aliases included)
:Insights todos qf                 " to the quickfix list instead
:Insights todos bug telescope      " a keyword by alias, and a UI — any order
```

Annotation comments — `TODO`, `FIX`, `AUDIT`, `REF`, `HACK` and whatever
else `todos.keywords` names, each with its aliases (`FIXME`, `BUG`, `ISSUE`
mean `FIX`) — across the tree, in one ripgrep pass. Every hit is shown as
`file:line  [KEYWORD] the comment`, sorted by file so the report reads in
tree order, and selecting one jumps there.

Tokens are order-independent. A UI name (`snacks`, `telescope`, `fzf`,
`qf`, `scratch`) picks where the report goes; anything else is a keyword
or alias, case-insensitive, and narrows the scan to that keyword's whole
word set. `<Tab>` completes both. With no UI token the report goes to
`todos.search.ui` — `"auto"` by default, which takes snacks, telescope or
fzf-lua in that order and the quickfix list when none is installed.

The command does not wait for ripgrep: the editor stays usable and the report
appears when the search is through (given up on after
`symbols.indexing.timeout_ms`). Running it again stops the search that is still
going, and only the newest one reports. The quickfix list and the scratch
report open without taking the focus, the scratch report in a split below the
window you asked from. A picker takes the focus, so once you are in another
window or buffer, or in Insert mode, it stays closed and a message names the
command that opens it; a report of insights.nvim does not count as another
window or buffer.

The scan matches the keywords as whole words, case-sensitively, and does
**not** require a colon after them: `-- TODO rewrite` and `-- TODO: rewrite`
are both annotations, because both are how they get written. A host that
wants the colon sets `todos.search.pattern = "\\b(KEYWORDS):"`. What the scan
cannot tell is whether a hit sits in a comment — a keyword in a string
literal is listed too; the in-buffer highlight (next paragraph) does make
that distinction.

The same keyword table also colours annotations in the buffer as you read
and write: the keyword as a filled block in its category's colour, the rest
of the comment in that colour's foreground, and the keyword's icon in the
sign column. Only keywords inside a comment (per Tree-sitter, or the syntax
stack where no parser is attached), only the lines on screen — see
[Automatic triggers](automatic-triggers.md).

### Unimported

```vim
:Insights unimported
```

Reports component tags used in the current buffer with no matching import or
local definition. A tag starting with an uppercase letter (`<Card />`) is a
component reference; lowercase tags are HTML elements and ignored. A name
counts as bound if it is imported (`import Card …`, `import { Card } …`,
or a line with `require(`) or
declared locally (`const` / `let` / `var` / `function` / `class` /
`interface` / `type` / `enum`).

This is a fast textual check, not a type-checker: it never reads other files,
so it cannot know whether the import actually resolves. Names you deliberately
leave unimported (globals, framework injections) go in `unimported.ignore`.

### Patterns

```vim
:Insights patterns [dir]
```

Shows which module of the project holds which design pattern (registry,
debounce, event bus, retry with backoff, state machine, memoize): location,
module, pattern, confidence, and whether the module is built by hand (`own`)
or uses the `lib.nvim` module of the pattern (`lib`). The detection is
`lib.nvim.patterns.detect`; this view only displays it and does not re-rate
the confidence. A finding under 0.6 is a guess: it is listed and marked `?`,
never left out. `gf` on a line jumps to the place; nothing is changed in the
code.

The scan runs in a headless Neovim of its own, so the editor stays usable
while it works (about 1 s for 100 files). It needs a `lib.nvim` that has
`patterns.detect`. The same table is available without the editor as
`scripts/insights.lua patterns` (see [the command line](cli.md)).

### Devserver

```vim
:Insights devserver list   " tracked servers in this session
:Insights devserver kill   " kill them all now
```

See [Automatic triggers](automatic-triggers.md) — this is mostly automatic.

## Symbol types

The symbol index uses the following type labels:

| Label | Meaning |
|-------|---------|
| `local` | Lua `local function foo()` |
| `global` | Lua `function foo()` (also `function M:foo()`); Python `async def` |
| `module` | Lua `function M.foo()` |
| `method` | Python indented `def` |
| `anonymous` | Lua `foo = function()` / `M.foo = function()`; a JS/TS line with `=>` |
| `exported` | JS/TS `export function foo()` |
| `unknown` | pattern matched but type not inferred: for example a top-level Python `def`, a plain JS/TS `function foo()`, Go, Rust, C/C++, Java, Ruby, PHP, and the Lua entries of `use_treesitter_for_lua` |
| `table` | Lua table constructor (`:Insights symbols … tables`) |
| `string` | Lua string literal (`:Insights symbols … strings`) |
