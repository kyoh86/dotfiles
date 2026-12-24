dofile("nvim/lua/kyoh86/conf/base64.lua")
local lines = { "a", "ab", "abc", "日本語" }
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
local output = {}
vim.print = function(...)
  assert(select("#", ...) == 1)
  table.insert(output, ...)
end
vim.cmd("1,2Base64Encode")
assert(vim.deep_equal(output, { "YQ==", "YWI=" }))
output = {}
vim.cmd("%Base64Encode!")
assert(vim.deep_equal(output, { "YQ", "YWI", "YWJj", vim.base64.encode(lines[4]) }))
vim.api.nvim_buf_set_lines(0, 0, -1, false, output)
output = {}
vim.cmd("%Base64Decode")
assert(vim.deep_equal(output, lines))
vim.api.nvim_win_set_cursor(0, { 2, 0 })
output = {}
vim.cmd.Base64Decode()
assert(vim.deep_equal(output, { "ab" }))
print("base64_test: ok")
