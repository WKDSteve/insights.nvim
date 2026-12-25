-- TESTS/isolate.lua -- a spec never reads or writes the data of the machine it runs on.
--
-- A child editor of testing.nvim gets an allowlist of the environment only, but its HOME is the real one, so the git a
-- spec or a sheet starts reads the user's global config (signing key, global hooks). A run without that child editor
-- inherits everything, and the reports and caches the plugin writes by default land in the real `stdpath()` folders.
-- TESTS/minimal_init.lua `dofile`s this before any code of the plugin runs:
--   * what names data, or changes what the plugin does with it, is unset (CI has none of it either);
--   * on Windows git reads no global config (the home folder is an empty one);
--   * outside a child of testing.nvim (which has folders of its own) `stdpath()` points into a throwaway folder.
-- A spec that needs one of these sets it itself, to a folder of its own.

local UNSET = {
  "REPOS_DIR",
  "NVIM_CONFIG_DIR",
  "NVIM_CONFIG",
  "RULES_VAULT",
  "TASKS_VAULT",
  "TASKS_MARKER_DOCS",
  -- git's own pointers (a run from a git hook has them): a fixture's `git commit` would go to the real repository
  "GIT_DIR",
  "GIT_WORK_TREE",
  "GIT_INDEX_FILE",
  "GIT_COMMON_DIR",
  "GIT_OBJECT_DIRECTORY",
  "GIT_NAMESPACE",
  "GIT_CONFIG",
  "GIT_CONFIG_SYSTEM",
  "GIT_CONFIG_COUNT",
  "GIT_CONFIG_PARAMETERS",
  "RIPGREP_CONFIG_PATH",
  -- what testing.nvim carries on for a child that runs on the user's config
  "TESTING_OUTER_REPOS_DIR",
  "TESTING_OUTER_NVIM_CONFIG_DIR",
  "TESTING_OUTER_RULES_VAULT",
  "TESTING_OUTER_TASKS_VAULT",
}

local STATE = {
  XDG_CONFIG_HOME = "config",
  XDG_DATA_HOME = "data",
  XDG_STATE_HOME = "state",
  XDG_CACHE_HOME = "cache",
}

local repos = vim.env.REPOS_DIR
for _, name in ipairs(UNSET) do
  vim.env[name] = nil
end

local sandbox = vim.fs.normalize(vim.fn.tempname()) .. "-sandbox"

-- No git of a spec reads the user's or the system's config (signing key, global hooks, aliases), on any system: the
-- global config is an empty file of this run. A fixture names its user itself. lib.nvim's reader of `.git` takes
-- `$GIT_CONFIG_GLOBAL` for a redirect and starts git instead: a spec that pins "no git start" unsets it for that call.
vim.fn.mkdir(sandbox, "p")
assert(io.open(sandbox .. "/gitconfig", "w")):close()
vim.env.GIT_CONFIG_GLOBAL = sandbox .. "/gitconfig"
vim.env.GIT_CONFIG_NOSYSTEM = "1"

-- lib.nvim's reader of `.git` looks into `$HOME/.gitconfig` by itself. On Windows, where the machines with such data
-- are, the home folder is an empty one (`$HOME` and `$USERPROFILE`, which must agree, in the native form). Not on other
-- systems: tools keep their installs below `$HOME`.
if vim.fn.has("win32") == 1 then
  vim.fn.mkdir(sandbox .. "/home", "p")
  -- the long form: the temp folder may be spelled short (`NAME~1`), and a `~` in the home folder reads as one more
  local home = (vim.uv.fs_realpath(sandbox .. "/home") or (sandbox .. "/home")):gsub("/", "\\")
  vim.env.HOME = home
  vim.env.USERPROFILE = home
end

-- a script a spec starts finds lib.nvim through `$REPOS_DIR` too: name the checkout itself instead
if repos and repos ~= "" and (vim.env.LIB_NVIM_DIR or "") == "" then
  local lib = repos .. "/lib.nvim"
  if vim.fn.isdirectory(lib .. "/lua/lib/nvim") == 1 then
    vim.env.LIB_NVIM_DIR = lib
  end
end

local env = vim.fn.environ()
-- A child of testing.nvim has `$TESTING_OUTER_XDG_STATE_HOME` (empty when the parent had none). Not `$TESTING_QUEUE`:
-- the in-process runner of testing.nvim switches it off too, and that editor has the folders of the machine.
if env.TESTING_OUTER_XDG_STATE_HOME == nil then
  for name, folder in pairs(STATE) do
    vim.fn.mkdir(sandbox .. "/" .. folder, "p")
    vim.env[name] = sandbox .. "/" .. folder
  end
end
