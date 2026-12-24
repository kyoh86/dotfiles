local dir = vim.fn.tempname()
vim.fn.mkdir(dir .. "/lua", "p")
local config = dofile("nvim/after/lsp/lua_ls.lua")
package.loaded["lazy.core.config"] = { plugins = { example = { dir = dir } } }
local notified
local client = {
  workspace_folders = { { name = dir } },
  settings = vim.deepcopy(config.settings),
  notify = function(_, method, params)
    assert(method == "workspace/didChangeConfiguration")
    notified = params.settings
  end,
}
config.on_init(client)
assert(not notified)
client.workspace_folders[1].name = vim.fn.stdpath("config")
config.on_init(client)
assert(notified == client.settings)
assert(vim.list_contains(notified.Lua.workspace.library, dir .. "/lua"))
assert(vim.list_contains(notified.Lua.workspace.library, vim.env.VIMRUNTIME .. "/lua"))
assert(not vim.list_contains(config.settings.Lua.workspace.library, dir .. "/lua"))
print("lua_ls_settings_test: ok")
