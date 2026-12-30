---@module 'insights.util.installed'
--- Whether a program can be started by its name. `executable()` says yes on Windows for a file of the current folder,
--- which `insights.util.start_argv` never starts: with an rg.exe in a cloned project a scan ran into a start error
--- where it has a message, or a way without ripgrep. With a lib.nvim that cannot tell the two apart it is
--- `executable()`.

---@param name string
---@return boolean
return function(name)
  local ok, executable = pcall(require, "lib.nvim.cross.executable")
  if ok and type(executable.installed) == "function" then
    return executable.installed(name)
  end
  return vim.fn.executable(name) == 1
end
