local function open_terminal(layout, use_file_dir)
  local dir
  if use_file_dir and vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) ~= "" then
    dir = vim.fn.expand("%:p:h")
  end
  vim.cmd[layout]()
  if dir then
    vim.cmd.lcd(vim.fn.fnameescape(dir))
  end
  vim.cmd.terminal()
  vim.cmd.startinsert()
end

for _, mapping in ipairs({
  { "tx", "new", false, "端末を横分割で開く" },
  { "tv", "vnew", false, "端末を縦分割で開く" },
  { "t<Tab>", "tabnew", false, "端末を新しいタブで開く" },
  { "tcx", "new", true, "ファイルのディレクトリで端末を横分割する" },
  { "tcv", "vnew", true, "ファイルのディレクトリで端末を縦分割する" },
}) do
  vim.keymap.set("n", mapping[1], function()
    open_terminal(mapping[2], mapping[3])
  end, { desc = mapping[4] })
end

-- Delegate to the same normal-mode mappings as an editing window (including panedit).
local terminal_normal = [[<C-\><C-n>]]
for _, key in ipairs({ "h", "j", "k", "l", "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<C-w>" }) do
  vim.keymap.set("t", "<C-w>" .. key, terminal_normal .. "<C-w>" .. key, { remap = true })
end

-- tmux enters layout-paredit with its prefix (Ctrl-Q) followed by Ctrl-W.
vim.keymap.set("n", "<C-q><C-w>", "<C-w><C-w>", { remap = true, desc = "panedit で分割を編集する" })
vim.keymap.set("t", "<C-q><C-w>", terminal_normal .. "<C-w><C-w>", { remap = true, desc = "panedit で分割を編集する" })

vim.api.nvim_create_autocmd("TermOpen", {
  group = vim.api.nvim_create_augroup("kyoh86.conf.terminal", { clear = true }),
  pattern = "term://*",
  callback = function(ev)
    vim.bo[ev.buf].scrollback = 100000
    vim.keymap.set("n", "<Up>", "[[", { buffer = ev.buf, remap = true, desc = "前のシェルプロンプトへ" })
    vim.keymap.set("n", "<Down>", "]]", { buffer = ev.buf, remap = true, desc = "次のシェルプロンプトへ" })
  end,
})
