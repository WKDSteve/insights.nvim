---@meta
---@module 'insights.config.@types'
--- Type definitions for the setup() options table. Loaded purely for LSP/
--- LuaLS diagnostics — required from config/init.lua, returns nothing usable.

---@alias Insights.CompressEngine
---| '"auto"'        # tar on Unix, PowerShell on Windows (default)
---| '"tar"'         # find + tar → .tar.gz  (Unix/macOS)
---| '"zip"'         # find + zip → .zip     (Unix/macOS, requires zip)
---| '"powershell"'  # PowerShell + .NET ZipFile → .zip  (Windows)

---@alias Insights.SymbolScope "cwd"|"buffer"
---@alias Insights.ImportsEngine "auto"|"treesitter"|"ripgrep"
---@alias Insights.DefinitionView "edit"|"float"

---@class Insights.Symbols.Languages
---@field lua boolean
---@field python boolean
---@field javascript boolean
---@field typescript boolean
---@field go boolean
---@field rust boolean
---@field c boolean
---@field cpp boolean
---@field java boolean
---@field ruby boolean
---@field php boolean

---@class Insights.Symbols.Indexing
---@field exclude_patterns string[]
---@field max_file_size_kb integer
---@field follow_symlinks boolean
---@field timeout_ms integer  per-rg-invocation timeout in ms (default 120000)

---@class Insights.Symbols.Cache
---@field enabled boolean
---@field dir string
---@field ttl_seconds integer  0 = never expire

---@class Insights.SymbolsConfig
---@field enable boolean
---@field default_scope Insights.SymbolScope
---@field languages Insights.Symbols.Languages
---@field use_treesitter_for_lua boolean
---@field indexing Insights.Symbols.Indexing
---@field cache Insights.Symbols.Cache
---@field progress_style Insights.ProgressStyle  Indicator while the cwd symbol index is built; needs lib.nvim, no-op without it

---@alias Insights.ProgressStyle
---| "auto"        # fidget.nvim when installed, else vim.notify
---| "notify"      # vim.notify
---| "statusline"  # headless; read via lib.nvim.progress.styles.statusline.active()
---| "fidget"      # fidget.nvim's LSP-style handles
---| "float"       # small floating window
---| "kit"         # like "float", themed via ui.kit

---@class Insights.MetricsConfig
---@field enable boolean
---@field output_file string
---@field analyze_lua boolean          analyze Lua source files
---@field analyze_misc boolean         analyze Markdown / TXT / JSON files
---@field show_file_tables boolean     detailed per-file table
---@field show_folder_tables boolean   per-folder aggregate table
---@field show_total_summary boolean   grand-total row
---@field show_ratios boolean          folder ratio analysis
---@field show_deviations boolean      deviations from global averages
---@field show_top_lists boolean       top-N files by lines/words
---@field show_misc_detailed boolean   per-file listing for misc files
---@field percent_mode "both"|"percent"|"numbers"  value display mode
---@field reverse_order boolean        summary first (vs. files first)
---@field top_n integer                items in top-N lists
---@field col_width integer            data column width in tables
---@field exclude_type_files boolean   exclude @types files from ratio analysis
---@field progress_style Insights.ProgressStyle  Indicator while the files are listed and read; needs lib.nvim, no-op without it

---@class Insights.TreeConfig
---@field enable boolean
---@field exclude_patterns string[]
---@field outdir string
---@field outfile_fmt string  "%s" expands to the project name

---@class Insights.FileinfoConfig
---@field enable boolean
---@field keymap string|false

---A `symbols_*` keymap. A bare string is the lhs, with the historical
---defaults (cwd, functions). The table form additionally picks what the
---mapping actually asks for, so `<leader>ps` can be "tables in this buffer".
---The UI is not a field: it is fixed by which key this is.
---@class Insights.SymbolsKeymap
---@field lhs string
---@field scope? "cwd"|"buffer"        default "cwd"
---@field type? "functions"|"tables"|"strings"  default "functions"
---@field rebuild? boolean             force a cache rebuild first; "functions" only

---@class Insights.KeymapsConfig
---@field enable boolean  false binds none of the global keymaps (fileinfo.keymap included)
---@field symbols_telescope string|false|Insights.SymbolsKeymap
---@field symbols_fzf string|false|Insights.SymbolsKeymap
---@field todos string|false      annotation comments in the configured picker
---@field todos_qf string|false   annotation comments to the quickfix list

---@class Insights.UIConfig
---@field close_keys string[]  buffer-local keys that close a scratch buffer / fileinfo float
---@field follow_key string    buffer-local key that follows path:line in a scratch buffer

---@class Insights.CompressConfig
---@field enable boolean
---@field engine Insights.CompressEngine
---@field outdir string  "" = compressed/ inside the source directory

---@class Insights.Imports.DefinitionKeymaps
---@field jump string|false
---@field preview string|false

---@class Insights.Imports.Definition
---@field view Insights.DefinitionView
---@field border string
---@field keymaps Insights.Imports.DefinitionKeymaps

---@class Insights.Imports.Languages
---@field lua boolean
---@field python boolean
---@field javascript boolean
---@field go boolean
---@field rust boolean
---@field c boolean

---@class Insights.Imports.Graph
---@field include_external boolean  show external modules as graph nodes too (default false — noisy)
---@field outdir string             PNG output directory
---@field layout string             Graphviz layout engine ("dot"|"neato"|"fdp"|"sfdp"|"twopi"|"circo")

---@class Insights.ImportsConfig
---@field enable boolean
---@field engine Insights.ImportsEngine
---@field output_file string
---@field languages Insights.Imports.Languages
---@field groups table<string, string[]>
---@field classify_external boolean
---@field definition Insights.Imports.Definition
---@field graph Insights.Imports.Graph
---@field progress_style Insights.ProgressStyle  Indicator while the import scan runs; needs lib.nvim, no-op without it

---@class Insights.ConflictsConfig
---@field enable boolean
---@field events string[]      autocmd events that trigger the scan; {} = manual only
---@field git_cmd string
---@field diff_filter string   git status code to match (either XY column); "U" = unmerged (the default set)
---@field open_qf boolean      :copen after populating the quickfix list
---@field notify boolean       notify with the conflicting file names

---@class Insights.UnimportedConfig
---@field enable boolean
---@field events string[]      autocmd events that trigger the check
---@field filetypes string[]   filetypes the check applies to
---@field ignore string[]      component names to never report

---@class Insights.DevserverConfig
---@field enable boolean
---@field prompt boolean       ask via ui.nvim's ui.kit; false = apply kill_on_exit silently
---@field kill_on_exit boolean the answer used when prompt = false
---@field patterns string[]    plain substrings matched case-insensitively against the terminal command

---@class Insights.Todos.SearchConfig
---@field ui "auto"|"snacks"|"telescope"|"fzf"|"qf"|"scratch"
---@field pattern string          PCRE2 template; `KEYWORDS` is replaced by the word alternation
---@field extensions string[]     {} = every file rg would search
---@field exclude_patterns string[]
---@field max_file_size_kb integer
---@field follow_symlinks boolean
---@field open_qf boolean

---@class Insights.Todos.HighlightConfig
---@field enable boolean
---@field comments_only boolean
---@field signs boolean
---@field sign_priority integer
---@field debounce_ms integer
---@field max_file_size_kb integer
---@field exclude_filetypes string[]

---@class Insights.TodosConfig
---@field enable boolean
---@field keywords table<string, Insights.Todos.Keyword|false>  see todos/keywords.lua
---@field colors table<string, string[]>   colour candidates per category, best first
---@field search Insights.Todos.SearchConfig
---@field highlight Insights.Todos.HighlightConfig

---@class InsightsConfig
---@field symbols Insights.SymbolsConfig
---@field metrics Insights.MetricsConfig
---@field tree Insights.TreeConfig
---@field fileinfo Insights.FileinfoConfig
---@field keymaps Insights.KeymapsConfig
---@field ui Insights.UIConfig
---@field compress Insights.CompressConfig
---@field imports Insights.ImportsConfig
---@field conflicts Insights.ConflictsConfig
---@field unimported Insights.UnimportedConfig
---@field devserver Insights.DevserverConfig
---@field todos Insights.TodosConfig
---@field commands boolean  false = register no user commands at all
---@field deps_popup? boolean  lib.nvim.deps "declared tools" popup once, ever, on first setup() after install (default true; needs lib.nvim.deps — a no-op without it)
---@field hover? boolean  Tell hover.nvim who imports the module under the cursor. Soft: without hover.nvim this does nothing. Default true.

--- What `setup()` accepts: the shape of `InsightsConfig` with every field
--- optional, nested tables included. The resolved `InsightsConfig` stays
--- strict, so a partial call is legal without every read of
--- `cfg.conflicts.open_qf` becoming a nil check.
---@class InsightsOpts
---@field symbols?    Insights.SymbolsOpts
---@field metrics?    Insights.MetricsOpts
---@field tree?       Insights.TreeOpts
---@field fileinfo?   Insights.FileinfoOpts
---@field keymaps?    Insights.KeymapsOpts|boolean  false = bind no global keymap
---@field ui?         Insights.UIOpts
---@field compress?   Insights.CompressOpts
---@field imports?    Insights.ImportsOpts
---@field conflicts?  Insights.ConflictsOpts
---@field unimported? Insights.UnimportedOpts
---@field devserver?  Insights.DevserverOpts
---@field todos?      Insights.TodosOpts
---@field commands?   boolean  false = register no user commands at all
---@field deps_popup? boolean  lib.nvim.deps "declared tools" popup once, ever, on first setup() after install (default true; needs lib.nvim.deps — a no-op without it)
---@field hover?      boolean  Tell hover.nvim who imports the module under the cursor. Soft: without hover.nvim this does nothing. Default true.

---@class Insights.SymbolsOpts
---@field enable?                 boolean
---@field default_scope?          Insights.SymbolScope
---@field languages?              Insights.Symbols.Languages
---@field use_treesitter_for_lua? boolean
---@field indexing?               Insights.Symbols.Indexing
---@field cache?                  Insights.Symbols.Cache
---@field progress_style?         Insights.ProgressStyle  Indicator while the cwd symbol index is built; needs lib.nvim, no-op without it

---@class Insights.MetricsOpts
---@field enable?             boolean
---@field output_file?        string
---@field analyze_lua?        boolean          analyze Lua source files
---@field analyze_misc?       boolean         analyze Markdown / TXT / JSON files
---@field show_file_tables?   boolean     detailed per-file table
---@field show_folder_tables? boolean   per-folder aggregate table
---@field show_total_summary? boolean   grand-total row
---@field show_ratios?        boolean          folder ratio analysis
---@field show_deviations?    boolean      deviations from global averages
---@field show_top_lists?     boolean       top-N files by lines/words
---@field show_misc_detailed? boolean   per-file listing for misc files
---@field percent_mode?       "both"|"percent"|"numbers"  value display mode
---@field reverse_order?      boolean        summary first (vs. files first)
---@field top_n?              integer                items in top-N lists
---@field col_width?          integer            data column width in tables
---@field exclude_type_files? boolean   exclude @types files from ratio analysis
---@field progress_style?    Insights.ProgressStyle  Indicator while the files are listed and read; needs lib.nvim, no-op without it

---@class Insights.TreeOpts
---@field enable?           boolean
---@field exclude_patterns? string[]
---@field outdir?           string
---@field outfile_fmt?      string  "%s" expands to the project name

---@class Insights.FileinfoOpts
---@field enable? boolean
---@field keymap? string|false

---@class Insights.KeymapsOpts
---@field enable?            boolean        false binds none of the global keymaps (fileinfo.keymap included)
---@field symbols_telescope? string|false|Insights.SymbolsKeymap
---@field symbols_fzf?       string|false|Insights.SymbolsKeymap
---@field todos?             string|false   annotation comments in the configured picker
---@field todos_qf?          string|false   annotation comments to the quickfix list

---@class Insights.UIOpts
---@field close_keys? string[]  buffer-local keys that close a scratch buffer / fileinfo float
---@field follow_key? string    buffer-local key that follows path:line in a scratch buffer

---@class Insights.CompressOpts
---@field enable? boolean
---@field engine? Insights.CompressEngine
---@field outdir? string  "" = compressed/ inside the source directory

---@class Insights.ImportsOpts
---@field enable?            boolean
---@field engine?            Insights.ImportsEngine
---@field output_file?       string
---@field languages?         Insights.Imports.Languages
---@field groups?            table<string, string[]>
---@field classify_external? boolean
---@field definition?        Insights.Imports.Definition
---@field graph?             Insights.Imports.Graph
---@field progress_style?    Insights.ProgressStyle  Indicator while the import scan runs; needs lib.nvim, no-op without it

---@class Insights.ConflictsOpts
---@field enable?      boolean
---@field events?      string[]      autocmd events that trigger the scan; {} = manual only
---@field git_cmd?     string
---@field diff_filter? string   git status code to match (either XY column); "U" = unmerged (the default set)
---@field open_qf?     boolean      :copen after populating the quickfix list
---@field notify?      boolean       notify with the conflicting file names

---@class Insights.UnimportedOpts
---@field enable?    boolean
---@field events?    string[]      autocmd events that trigger the check
---@field filetypes? string[]   filetypes the check applies to
---@field ignore?    string[]      component names to never report

---@class Insights.DevserverOpts
---@field enable?       boolean
---@field prompt?       boolean       ask via ui.nvim's ui.kit; false = apply kill_on_exit silently
---@field kill_on_exit? boolean the answer used when prompt = false
---@field patterns?     string[]    plain substrings matched case-insensitively against the terminal command

---@class Insights.Todos.SearchOpts
---@field ui?               "auto"|"snacks"|"telescope"|"fzf"|"qf"|"scratch"
---@field pattern?          string    PCRE2 template; `KEYWORDS` is replaced by the word alternation
---@field extensions?       string[]  {} = every file rg would search
---@field exclude_patterns? string[]  rg `--glob !` patterns
---@field max_file_size_kb? integer
---@field follow_symlinks?  boolean
---@field open_qf?          boolean   :copen when the report goes to the quickfix list

---@class Insights.Todos.HighlightOpts
---@field enable?            boolean
---@field comments_only?     boolean   only a keyword inside a comment is coloured
---@field signs?             boolean   the keyword's icon in the sign column
---@field sign_priority?     integer   which sign wins where a line has several
---@field debounce_ms?       integer   after a change; 0 = immediately
---@field max_file_size_kb?  integer   larger files are left alone
---@field exclude_filetypes? string[]

---@class Insights.TodosOpts
---@field enable?    boolean
---@field keywords?  table<string, Insights.Todos.Keyword|false>  per-entry override; `false` drops a shipped keyword
---@field colors?    table<string, string[]>  colour candidates per category, best first: a highlight group name or `#rrggbb`
---@field search?    Insights.Todos.SearchOpts
---@field highlight? Insights.Todos.HighlightOpts
return {}
