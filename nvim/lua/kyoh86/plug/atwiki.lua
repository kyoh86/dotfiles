local dir = vim.fn.expand("~/dev/gh/kyoh86/cieloli/.wt/main/nvim")

---@type LazySpec
local spec = {
  name = "atwiki",
  dir = dir,
  enabled = vim.fn.isdirectory(dir) == 1,
  ft = "atwiki",
  dependencies = { "andymass/vim-matchup" },
}
return spec
