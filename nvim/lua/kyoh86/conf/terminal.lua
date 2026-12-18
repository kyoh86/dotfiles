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

for _, key in ipairs({ "h", "j", "k", "l" }) do
  local move = "<Cmd>wincmd " .. key .. "<CR>"
  vim.keymap.set("t", "<C-w>" .. key, move)
  vim.keymap.set("t", "<C-w><C-" .. key .. ">", move)
end

vim.keymap.set("n", "<C-q><C-w>", "<C-w><C-w>", { remap = true, desc = "panedit で分割を編集する" })
for _, key in ipairs({ "<C-w><C-w>", "<C-q><C-w>" }) do
  vim.keymap.set("t", key, [[<C-\><C-n><C-w><C-w>]], { remap = true, desc = "panedit で分割を編集する" })
end

local group = vim.api.nvim_create_augroup("kyoh86.conf.terminal", { clear = true })
-- Neovim leaves Terminal-mode before it replays a mouse click in the other window.
local mouse_leave
vim.keymap.set("t", "<LeftMouse>", function()
  mouse_leave = vim.api.nvim_get_current_buf()
  vim.schedule(function()
    mouse_leave = nil
  end)
  return "<LeftMouse>"
end, { expr = true })
vim.api.nvim_create_autocmd("BufLeave", {
  group = group,
  pattern = "term://*",
  callback = function(ev)
    vim.b[ev.buf].terminal_input = vim.fn.mode() == "t" or mouse_leave == ev.buf
    vim.cmd.stopinsert()
  end,
})
vim.api.nvim_create_autocmd("BufEnter", {
  group = group,
  pattern = "term://*",
  callback = function(ev)
    if vim.b[ev.buf].terminal_input and not vim.b[ev.buf].terminal_exited then
      vim.cmd.startinsert()
    end
  end,
})
vim.api.nvim_create_autocmd("TermClose", {
  group = group,
  nested = true,
  callback = function(ev)
    -- The default TermClose handler may already have wiped a successful shell.
    if not vim.api.nvim_buf_is_loaded(ev.buf) then
      return
    end
    if vim.b[ev.buf].terminal_shell and vim.v.event.status >= 0 then
      vim.api.nvim_buf_delete(ev.buf, { force = true })
    else
      vim.b[ev.buf].terminal_exited = true
    end
  end,
})

vim.api.nvim_create_autocmd("TermOpen", {
  group = group,
  pattern = "term://*",
  callback = function(ev)
    -- Identify a plain :terminal while its job is still attached.
    local argv = vim.api.nvim_get_chan_info(vim.bo[ev.buf].channel).argv or {}
    vim.b[ev.buf].terminal_shell = table.concat(argv, " ") == vim.o.shell
    vim.bo[ev.buf].scrollback = 100000
    vim.keymap.set("n", "<Up>", "[[", { buffer = ev.buf, remap = true, desc = "前のシェルプロンプトへ" })
    vim.keymap.set("n", "<Down>", "]]", { buffer = ev.buf, remap = true, desc = "次のシェルプロンプトへ" })
  end,
})
