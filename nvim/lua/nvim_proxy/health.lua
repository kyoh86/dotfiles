local M = {}

function M.check()
  vim.health.start("nvim-proxy")
  require("kyoh86.lib.nvim_proxy_service").report(vim.health)
end

return M
