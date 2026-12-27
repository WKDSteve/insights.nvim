-- TESTS/literal_walk_spec.lua — the unimported walk without ripgrep: a folder called `$NAME` while that
-- variable is set is walked itself, not the folder the variable leads to. With a lib.nvim that has no
-- `fs.literal.dir` the walk still works.

return function(H)
  local eq = H.eq

  local function put(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path, { expand_env = false }), "p")
    vim.fn.writefile(lines, path)
  end

  local cli = require("insights.cli")
  require("insights.config").setup({})

  local function upvalue(fn, wanted)
    for i = 1, 60 do
      local name, value = debug.getupvalue(fn, i)
      if name == wanted then
        return value
      end
    end
    error("no upvalue " .. wanted)
  end
  local run = upvalue(cli.run, "RUN").unimported

  local function seed(folder, side)
    put(folder .. "/sub/" .. side .. ".jsx", { "export default () => <Missing />" })
  end

  local function walk(folder)
    local executable = vim.fn.executable
    vim.fn.executable = function()
      return 0
    end
    local ok, result = pcall(run, {}, folder)
    vim.fn.executable = executable
    assert(ok, tostring(result))
    local got = {}
    for _, item in ipairs(result.items) do
      got[#got + 1] = item.file
    end
    table.sort(got)
    return table.concat(got, ",")
  end

  local expected = "sub/literal.jsx"
  local plain_expected = "sub/plain.jsx"

  local base = vim.fs.normalize(vim.fn.tempname(), { expand_env = false })
  local literal_dir, decoy, plain = base .. "/$LITWALK_SPEC", base .. "/decoy", base .. "/plain"
  local env, cwd = vim.env.LITWALK_SPEC, vim.uv.cwd()
  local MODULE = "lib.nvim.fs.literal"
  local loaded, preload = package.loaded[MODULE], package.preload[MODULE]
  vim.env.LITWALK_SPEC = "decoy"

  local ok, err = pcall(function()
    seed(literal_dir, "literal")
    seed(decoy, "decoy")
    seed(plain, "plain")
    eq(walk(literal_dir), expected, "a folder named $NAME is walked literally")

    -- a lib.nvim from before `dir`
    local older = vim.tbl_extend("force", {}, require(MODULE))
    older.dir = nil
    package.loaded[MODULE] = older
    eq(walk(plain), plain_expected, "an older lib.nvim: vim.fs.dir")

    -- no such module at all
    package.loaded[MODULE] = nil
    package.preload[MODULE] = function()
      error("module '" .. MODULE .. "' not found")
    end
    eq(walk(plain), plain_expected, "no lib.nvim.fs.literal: vim.fs.dir")
  end)

  package.loaded[MODULE], package.preload[MODULE] = loaded, preload
  vim.env.LITWALK_SPEC = env
  assert(vim.uv.chdir(cwd))
  vim.fn.delete(base, "rf")
  assert(ok, tostring(err))
end
