dofile("nvim/lua/kyoh86/conf/lsp_ctrl.lua")
local called = {}
local function client(name)
  return {
    name = name,
    _restart = function()
      called[name] = (called[name] or 0) + 1
    end,
  }
end
local clients = { client("one"), client("two"), client("two") }
local original = vim.lsp.get_clients
vim.lsp.get_clients = function(filter)
  return vim.tbl_filter(function(c)
    return not filter or (not filter.bufnr and c.name == filter.name)
  end, clients)
end
vim.cmd.LspRestart()
assert(vim.deep_equal(called, { one = 1, two = 2 }))
called = {}
vim.cmd.LspRestart("two")
assert(vim.deep_equal(called, { two = 2 }))
vim.lsp.get_clients = original
print("lsp_restart_test: ok")
