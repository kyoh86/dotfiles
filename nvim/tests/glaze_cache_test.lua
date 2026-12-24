vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local Cache = require("kyoh86.lib.cache")
local path = vim.fn.tempname()
local first, second = Cache.new(path), Cache.new(path)
first:set("one", "A")
second:set("two", "B")
assert(Cache.new(path):tryget("one") == "A")
first:del("one")
assert(Cache.new(path):tryget("two") == "B")
local rename = vim.uv.fs_rename
vim.uv.fs_rename = function()
  return nil, "simulated write failure"
end
assert(not pcall(first.set, first, "two", "lost"))
vim.uv.fs_rename = rename
assert(Cache.new(path):tryget("two") == "B")
for _, contents in ipairs({ "", "{broken", "null", "[1]" }) do
  vim.fn.writefile({ contents }, path)
  assert(not Cache.new(path):has("two"))
  second:clear()
  assert(not Cache.new(path):has("two"))
end
print("glaze_cache_test: ok")
