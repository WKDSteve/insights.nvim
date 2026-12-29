---@module 'insights.util.installed'
--- Whether a program can be started. On Windows `vim.fn.executable` also says yes for a file of the current folder,
--- which `insights.util.start_argv` never starts (`lib.nvim.cross.executable.installed`). With an older lib.nvim it is
--- `vim.fn.executable`.

---@param name string
---@return boolean
return function(name)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if ok and type(executable.installed) == "function" then
    return executable.installed(name)
  end
  return vim.fn.executable(name) == 1
end
