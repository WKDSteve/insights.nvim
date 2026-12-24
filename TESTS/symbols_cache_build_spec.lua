-- TESTS/symbols_cache_build_spec.lua -- what an index build may leave in the cache.
--
-- The real cache on disk, in a fixture directory; ripgrep is a stand-in whose answers arrive when the spec says so,
-- which is when things happen to a build: a `:cd`, a saved file, a killed process.

return function(H)
  local config = require("insights.config")
  local replaced = { "insights.scan.rg", "insights.symbols.rg_index", "lib.nvim.progress" }
  local saved = {}
  for _, name in ipairs(replaced) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  local answer, during
  local dir, cleanup = H.fixture("symbols-cache-build")
  dir = vim.fn.fnamemodify(dir, ":p"):gsub("/$", "")
  local before = vim.fn.getcwd()
  package.loaded["lib.nvim.progress"] = {
    create = function()
      return setmetatable({}, {
        __index = function()
          return function() end
        end,
      })
    end,
  }
  package.loaded["insights.scan.rg"] = {
    build_cmd = function(_, exts)
      return { "rg", exts = exts }
    end,
    build_files_cmd = function()
      return { "rg", "--files" }
    end,
    exec_async = function(_, cb)
      vim.schedule(function()
        cb({ "a.lua", "b.go" }, 0)
      end)
      return { kill = function() end }
    end,
    run_async = function(_, label, cb)
      vim.schedule(function()
        if during then
          during()
        end
        cb(unpack(answer[label], 1, 3))
      end)
      return { kill = function() end }
    end,
  }

  local rg_index = require("insights.symbols.rg_index")
  local cache = require("insights.scan.cache")
  local languages = {}
  for lang in pairs(require("insights.config.DEFAULTS").symbols.languages) do
    languages[lang] = lang == "lua" or lang == "go"
  end

  local ok_body, err_body = pcall(function()
    local one, two = dir .. "/one", dir .. "/two"
    vim.fn.mkdir(one, "p")
    vim.fn.mkdir(two, "p")
    local src = one .. "/a.lua"
    vim.fn.writefile({ "local function alpha() end" }, src)
    vim.uv.fs_utime(src, os.time() - 100, os.time() - 100)
    local hits = { src .. ":1:1:local function alpha() end" }

    ---@param name string
    ---@return InsightsConfig
    local function setup(name)
      config.setup({
        symbols = { languages = languages, cache = { enabled = true, dir = dir .. "/" .. name } },
      })
      return config.get()
    end
    local function load(cfg)
      return cache.load(cfg.symbols.cache.dir, "symbols", 0, rg_index.cache_variant(cfg.symbols))
    end

    -- A pass that was stopped (time limit, OOM killer): the rest is shown, but not remembered as the whole.
    vim.fn.chdir(one)
    answer = { lua = { hits, nil, 0 }, go = { {}, "go: rg timed out", -1 } }
    local cfg = setup("cache-partial")
    H.eq(#rg_index.get(cfg), 1, "the languages that were searched are answered")
    H.eq(load(cfg), nil, "an index with a language missing is not cached")
    answer.go = { {}, nil, 1 }
    rg_index.get(cfg)
    H.ok(load(cfg), "a complete one is")

    -- `:cd` while the build runs: the index belongs to the directory it was built for.
    cfg = setup("cache-cd")
    during = function()
      vim.fn.chdir(two)
    end
    rg_index.get(cfg)
    during = nil
    H.eq(load(cfg), nil, "the other project does not get this one's symbols")
    vim.fn.chdir(one)
    H.ok(load(cfg), "the project that was scanned does")

    -- A file saved after ripgrep read it: the index shows its old state.
    cfg = setup("cache-edit")
    during = function()
      vim.uv.fs_utime(src, os.time(), os.time())
    end
    rg_index.get(cfg)
    during = nil
    local edited, reason = load(cfg)
    H.eq(edited, nil, "an index older than one of its files is not served")
    H.eq(reason, "source files changed", "and says why")
    vim.uv.fs_utime(src, os.time() - 100, os.time() - 100)
    -- NEXT
  end)

  vim.fn.chdir(before)
  for _, name in ipairs(replaced) do
    package.loaded[name] = saved[name]
  end
  config.setup({})
  cleanup()
  if not ok_body then
    error(err_body, 0)
  end
end
