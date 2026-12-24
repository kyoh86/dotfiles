dofile("nvim/lua/kyoh86/conf/qfadd.lua")
local items = {}
for i = 1, 4 do
  items[i] = { filename = "sample", lnum = i, text = "line " .. i, nr = 20 + i }
end
vim.fn.setqflist(items)
vim.cmd.copen()
vim.cmd("2,3QfAdd -new -hidden")
local selected = vim.fn.getqflist()
assert(#selected == 2 and selected[1].nr == 22 and selected[2].text == "line 3")
vim.cmd.cclose()
vim.fn.setloclist(0, items)
vim.cmd.lopen()
vim.cmd("4QfAdd -hidden")
assert(vim.fn.getqflist()[3].text == "line 4")
print("qfadd_test: ok")
