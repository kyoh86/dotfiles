vim.api.nvim_create_user_command("LspRestart", function(opts)
  local names = opts.fargs
  if #names == 0 then
    -- Native :lsp restart without names only targets the current buffer.
    local seen = {}
    for _, client in ipairs(vim.lsp.get_clients()) do
      if not seen[client.name] then
        seen[client.name] = true
        table.insert(names, client.name)
      end
    end
  end
  if #names > 0 then
    vim.cmd.lsp({ args = vim.list_extend({ "restart" }, names) })
  end
end, { nargs = "*" })
