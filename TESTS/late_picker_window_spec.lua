-- TESTS/late_picker_window_spec.lua -- a telescope or fzf-lua list whose scan ends after the user went on to another
-- window does not open over it: it is named to the user, with the command that opens it.

return function(H)
  local api = vim.api
  local config = require("insights.config")
  local imports = require("insights.imports")
  local symbols = require("insights.symbols")
  config.setup({ imports = { output_file = "" } })

  local names = { "telescope", "fzf-lua", "insights.ui.telescope", "insights.ui.fzf" }
  local real = { notify = vim.notify, scan = imports.scan_cwd_async, get = symbols.get_async }
  local loaded = {}
  for _, name in ipairs(names) do
    loaded[name] = package.loaded[name] or false
  end

  local opened, said, answer
  package.loaded["telescope"], package.loaded["fzf-lua"] = {}, {}
  for _, ui in ipairs({ "telescope", "fzf" }) do
    package.loaded["insights.ui." .. ui] = {
      open = function()
        opened[#opened + 1] = ui
      end,
    }
  end

  local ok, err = pcall(function()
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    -- the scans, answered when the case says so
    symbols.get_async = function(_, _, done)
      answer = function()
        done({ { filename = "a.lua", lnum = 1, func_type = "local", name = "go" } })
      end
    end
    imports.scan_cwd_async = function(cb)
      answer = function()
        cb({
          entries = { { module = "x.y", filename = "a.lua", lnum = 1, lang = "lua" } },
          counts = {},
          externals = {},
          lang_totals = { lua = 1 },
          methods = {},
        })
      end
    end

    local lists = {}
    for _, ui in ipairs({ "telescope", "fzf" }) do
      lists["Insights symbols cwd functions " .. ui] = function()
        require("insights.symbols.open").open({ ui = ui })
      end
      lists["Insights imports lua x " .. ui] = function()
        imports.run({ "lua", "x" }, ui)
      end
    end

    for command, ask in pairs(lists) do
      local ui = command:match("%a+$")
      local function start()
        vim.cmd("silent! only | enew")
        opened, said, answer = {}, {}, nil
        ask()
        H.ok(answer, command .. ": the scan runs")
      end

      start()
      answer()
      H.eq(table.concat(opened, ","), ui, command .. ": opens for the user who stayed")

      start()
      vim.cmd("new")
      local other = api.nvim_get_current_win()
      answer()
      H.eq(#opened, 0, command .. ": does not open over another window")
      H.eq(api.nvim_get_current_win(), other, command .. ": and leaves the focus")
      H.contains(
        said[#said],
        "`:" .. command .. "`",
        command .. ": the user is told how to open it"
      )

      start()
      vim.cmd("enew")
      api.nvim_win_set_buf(0, api.nvim_create_buf(true, false))
      answer()
      H.eq(#opened, 0, command .. ": nor over another buffer in the same window")
    end
  end)

  vim.notify, imports.scan_cwd_async, symbols.get_async = real.notify, real.scan, real.get
  for name, mod in pairs(loaded) do
    package.loaded[name] = mod or nil
  end
  vim.cmd("silent! only | silent! %bwipeout!")
  config.setup({})
  if not ok then
    error(err, 0)
  end
end
