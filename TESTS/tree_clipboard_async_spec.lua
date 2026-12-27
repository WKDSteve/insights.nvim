-- TESTS/tree_clipboard_async_spec.lua
-- `:Insights clipboard` does not wait for the clipboard tool: the callback form
-- of `copy_to_clipboard` is called and the message comes after the copy
-- answered. The clipboard is a stand-in; the real one is neither read nor
-- written, and no shell is started.

return function(H)
  local LIB = "lib.nvim.cross.copy_to_clipboard"
  local names = { LIB, "insights.util.platform", "insights.tree", "insights.tree.names" }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded[name]
    package.loaded[name] = nil
  end

  -- the project has a tree of its own (which file that is, is `tree_collision_spec`'s subject)
  package.loaded["insights.tree.names"] = {
    find = function()
      return "proj-tree.txt"
    end,
  }

  local events, pending, old_lib = {}, nil, false
  package.loaded[LIB] = function(_, on_done)
    if old_lib then
      events[#events + 1] = "copy:blocking"
      return true
    end
    events[#events + 1] = on_done and "copy:callback" or "copy:blocking"
    pending = on_done
    if not on_done then
      return true
    end
  end

  local orig_filereadable, orig_readfile = vim.fn.filereadable, vim.fn.readfile
  local ok, err = pcall(function()
    local tree = require("insights.tree")
    vim.fn.filereadable = function()
      return 1
    end
    vim.fn.readfile = function()
      return { "a.lua", "b.lua" }
    end

    local function report(success, msg)
      events[#events + 1] = ("report:%s:%s"):format(tostring(success), msg)
    end

    tree.copy_to_clipboard(report)
    H.eq(table.concat(events, " "), "copy:callback", "tree: nothing is reported before the copy")
    if pending then
      pending(true)
    end
    H.eq(
      table.concat(events, " "),
      "copy:callback report:true:tree copied to clipboard",
      "tree: the message comes after the copy"
    )

    events, pending = {}, nil
    tree.copy_to_clipboard(report)
    if pending then
      pending(false)
    end
    H.eq(
      table.concat(events, " "),
      "copy:callback report:false:clipboard backend unavailable",
      "tree: a failed copy is reported"
    )

    events, old_lib = {}, true
    tree.copy_to_clipboard(report)
    H.ok(
      vim.wait(1000, function()
        return #events == 2
      end),
      "tree: an older lib.nvim still answers"
    )
    H.eq(events[2], "report:true:tree copied to clipboard", "tree: with the result of its copy")
  end)

  vim.fn.filereadable, vim.fn.readfile = orig_filereadable, orig_readfile
  for _, name in ipairs(names) do
    package.loaded[name] = saved[name]
  end
  if not ok then
    error(err, 0)
  end
end
