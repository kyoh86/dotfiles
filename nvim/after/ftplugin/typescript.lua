vim.api.nvim_buf_create_user_command(0, "DenoCache", function()
  require("kyoh86.lib.pick").terminal({ "deno", "cache", vim.fn.expand("%:p") }, nil, "new")
end, {})
