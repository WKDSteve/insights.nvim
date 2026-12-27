-- TESTS/first_word_spec.lua — surplus words are refused and nothing runs.
--
-- `:Insights devserver kill 3000` must not kill every tracked dev server. Driven through the real `:Insights`
-- command; the dev server and compress modules are recorders, so no process is touched and nothing is archived.

return function(H)
  local calls = {} ---@type string[]
  local stubs = {
    ["insights.devserver"] = {
      kill_all_async = function()
        calls[#calls + 1] = "kill"
      end,
      tracked = function()
        calls[#calls + 1] = "list"
        return {}
      end,
    },
    ["insights.compress"] = {
      compress = function()
        calls[#calls + 1] = "compress"
      end,
    },
  }
  local registry = "insights.bindings.usrcmds"
  local saved = {}
  for module, stub in pairs(stubs) do
    saved[module] = package.loaded[module]
    package.loaded[module] = stub
  end
  saved[registry] = package.loaded[registry]
  package.loaded[registry] = nil

  local cfg = require("insights.config").get()
  local devserver_cfg, compress_cfg = cfg.devserver, cfg.compress
  cfg.devserver = vim.tbl_extend("force", devserver_cfg or {}, { enable = true })
  cfg.compress = vim.tbl_extend("force", compress_cfg or {}, { enable = true })

  local notify = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function() end

  local ok, err = pcall(function()
    require(registry).setup()

    ---@param cmd string
    ---@return string
    local function run(cmd)
      calls = {}
      -- A refusal may surface as an error of the command; the recorded calls are the verdict.
      pcall(vim.api.nvim_command, cmd)
      vim.wait(20)
      return table.concat(calls, " ; ")
    end

    H.eq(run("Insights devserver kill"), "kill", "control: kill")
    H.eq(run("Insights compress"), "compress", "control: compress")

    for _, cmd in ipairs({
      "Insights devserver kill 3000",
      "Insights devserver list now",
      "Insights devserver kil",
      "Insights compress my old dir",
    }) do
      H.eq(run(cmd), "", "surplus: nothing runs for " .. cmd)
    end
  end)

  vim.notify = notify
  cfg.devserver, cfg.compress = devserver_cfg, compress_cfg
  for module in pairs(stubs) do
    package.loaded[module] = saved[module]
  end
  package.loaded[registry] = saved[registry]
  pcall(vim.api.nvim_del_user_command, "Insights")
  H.ok(ok, tostring(err))
end
