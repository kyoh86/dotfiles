-- Exercise the default vim.ui.input inside the real mini.pick event loop.
vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local lazy = vim.fn.stdpath("data") .. "/lazy/"
vim.opt.rtp:prepend(vim.env.NVIM_PICK_PATH or lazy .. "mini.pick")
vim.opt.rtp:prepend(vim.env.NVIM_EXTRA_PATH or lazy .. "mini.extra")
local cache_dir = vim.fn.tempname()
local stdpath = vim.fn.stdpath
vim.fn.stdpath = function(kind)
  if kind == "cache" then
    return cache_dir
  end
  return stdpath(kind)
end
vim.g.onepassword = { command = "dummy-op", account = "dummy" }
vim.system = function(args, _, callback)
  assert(args[1] == "dummy-op")
  vim.schedule(function()
    if args[#args] == "op://dummy/item/typo" then
      callback({ code = 1, stderr = "field not found" })
    else
      callback({ code = 0, stdout = "dummy" })
    end
  end)
  return { kill = function() end }
end
package.loaded["kyoh86.lib.http"] = {
  request = function(_, callback)
    vim.schedule(function()
      callback(nil, { data = { posts = { { id = 1, title = "Fixture", body = "Body" } }, meta = {} } })
    end)
    return function() end
  end,
}
local prompts = 0
local builtin = vim.ui.input
vim.ui.input = function(opts, callback)
  prompts = prompts + 1
  vim.defer_fn(function()
    local keys = prompts == 1 and "op://dummy/item/typo<CR>" or "<C-u>op://dummy/item/token<CR>"
    vim.api.nvim_input(vim.keycode(keys))
  end, 20)
  builtin(opts, callback)
end
local selections = 0
local select = vim.ui.select
vim.ui.select = function(items, opts, cb)
  selections = selections + 1
  vim.defer_fn(function()
    vim.api.nvim_input(vim.keycode("1<CR>"))
  end, 20)
  select(items, opts, cb)
end
local pick = require("mini.pick")
dofile("nvim/lua/kyoh86/plug/pick.lua").config()
local P = require("kyoh86.lib.pick")
local timer = vim.uv.new_timer()
local checked = false
local attempts = 0
timer:start(
  10,
  10,
  vim.schedule_wrap(function()
    attempts = attempts + 1
    local items = pick.get_picker_items()
    if items and #items > 0 then
      assert(items[1].path == "docbase://post;domain=wacul&postId=1")
      checked = true
      timer:stop()
      timer:close()
      vim.api.nvim_input(vim.keycode("<Esc>"))
    elseif attempts > 200 then
      timer:stop()
      timer:close()
      vim.fn.delete(cache_dir, "rf")
      error("Picker/reference input timed out")
    end
  end)
)
local ok, err = xpcall(function()
  P.registry.docbase_posts.run({})
end, debug.traceback)
vim.fn.delete(cache_dir, "rf")
require("kyoh86.lib.onepassword").clear()
assert(ok, err)
assert(checked and prompts == 2 and selections == 1)
print("onepassword_picker_test: ok")
vim.cmd("qa!")
