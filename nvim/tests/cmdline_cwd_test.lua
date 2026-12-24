vim.cmd.file("first.txt")
dofile("nvim/lua/kyoh86/conf/cmdline_cwd.lua")
vim.cmd.edit("other/日本語 file.txt")
for key, path in pairs({ t = "%:t", p = "%:p", pp = "%:p", ph = "%:p:h", h = "%:h" }) do
  local command = ":let g:test_path = '<C-x>" .. key .. "'<CR>"
  vim.api.nvim_feedkeys(vim.keycode(command), "mx", false)
  assert(vim.g.test_path == vim.fn.expand(path), key)
end
print("cmdline_cwd_test: ok")
