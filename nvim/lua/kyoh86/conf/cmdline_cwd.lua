for key, path in pairs({
  ["<C-x>t"] = "%:t",
  ["<C-x>p"] = "%:p",
  ["<C-x>pp"] = "%:p",
  ["<C-x>ph"] = "%:p:h",
  ["<C-x>h"] = "%:h",
}) do
  vim.keymap.set("c", key, function()
    return vim.fn.expand(path)
  end, { expr = true, replace_keycodes = false })
end
