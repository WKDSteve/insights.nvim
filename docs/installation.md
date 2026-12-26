# Installation

## Requirements

| Tool | Required | Purpose |
|------|----------|---------|
| Neovim | **≥ 0.11** | core |
| [`lib.nvim`](https://github.com/WKDSteve/lib.nvim) | **yes** | shared notify, cross-platform helpers |
| [`ui.nvim`](https://github.com/WKDSteve/ui.nvim) | **yes**, for the default config | `ui.kit.confirm` backs the dev-server-detected prompt (`devserver.prompt = true`, the default); no fallback — set `devserver.prompt = false` to opt out instead of installing it. The `?` cheatsheet in report scratch buffers uses `ui.kit.viewer` when available and falls back to a plain scratch buffer otherwise — it never blocks `:Insights metrics`/`smells`/`imports`/`symbols … scratch` |
| `rg` (ripgrep) | **yes** | symbol indexing |
| `git` | optional | conflict scan (`conflicts`) |
| `telescope.nvim` | optional | telescope picker |
| `fzf-lua` | optional | fzf picker |
| Tree-sitter `lua` parser | optional (Neovim ships one) | TS-based Lua scanners + accurate import analysis; the `nvim-treesitter` plugin is not needed |
| `dot` (graphviz) | optional | layout for `:Insights imports graph` |
| [`images.nvim`](https://github.com/WKDSteve/images.nvim) | optional | renders the dependency graph in the editor |
| [`hover.nvim`](https://github.com/WKDSteve/hover.nvim) | optional | reverse-import info in a float |

`rg` and `dot` are declared in [docs/install.json](install.json) and read by
lib.nvim's
[deps module](https://github.com/WKDSteve/lib.nvim/blob/main/lua/lib/nvim/deps/README.md).
A popup explains what is missing the first time `setup()` runs after installing;
`:Lib deps show insights.nvim` repeats it any time, and it is folded into
`:checkhealth insights`. Turn the popup off in this plugin's own spec with
`deps_popup = false`, or globally with
`vim.g.lib_nvim_deps_disable_first_run = true`.

## Installation

insights.nvim is lazy by design: `plugin/insights.lua` only sets
a load guard, and every command runs through the single `:Insights`
entry point. Load it on `cmd = "Insights"` — there is no benefit to
loading it eagerly.

> **If you use the automatic triggers**, load the plugin at startup
> (`lazy = false`) instead. The `conflicts`, `unimported`, `devserver` and
> `todos.highlight` autocmds are registered by `setup()`, so lazy-loading on
> `cmd` means they never fire — nothing would register until you ran
> `:Insights` by hand. Keep `cmd = "Insights"` only if all four are
> `enable = false`.
> See [Automatic triggers](automatic-triggers.md).

### lazy.nvim

```lua
{
  "WKDSteve/insights.nvim",
  dependencies = { "WKDSteve/lib.nvim", "WKDSteve/ui.nvim" },
  cmd = "Insights",
  keys = {
    { "<leader>ps", desc = "Project symbols (telescope)" },
    { "<leader>pS", desc = "Project symbols (fzf)" },
  },
  config = function()
    require("insights").setup()
  end,
}
```

### packer.nvim

```lua
use {
  "WKDSteve/insights.nvim",
  requires = { "WKDSteve/lib.nvim", "WKDSteve/ui.nvim" },
  cmd = "Insights",
  config = function()
    require("insights").setup()
  end,
}
```

### vim-plug

```vim
Plug 'WKDSteve/lib.nvim'
Plug 'WKDSteve/ui.nvim'
Plug 'WKDSteve/insights.nvim'
```

```lua
" after plug#end()
require("insights").setup()
```

vim-plug has no built-in lazy-loading by command; the `setup()` call itself
is cheap (it spawns no process; with the defaults the `conflicts` check runs
`git` once on `VimEnter`).

## Health check

```vim
:checkhealth insights
```

Reports: Neovim version, `rg` availability, picker plugins, Tree-sitter,
configuration summary, and cache status.
