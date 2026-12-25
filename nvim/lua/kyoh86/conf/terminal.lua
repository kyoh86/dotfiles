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
  { "tfx", "new", true, "ファイルのディレクトリで端末を横分割する" },
  { "tfv", "vnew", true, "ファイルのディレクトリで端末を縦分割する" },
  { "tf<Tab>", "tabnew", true, "ファイルのディレクトリで端末を新しいタブに開く" },
}) do
  vim.keymap.set("n", mapping[1], function()
    open_terminal(mapping[2], mapping[3])
  end, { desc = mapping[4] })
end

vim.api.nvim_create_user_command("Codex", function(opts)
  if vim.fn.executable("codex") == 0 then
    vim.notify("codex が PATH に見つかりません", vim.log.levels.ERROR)
    return
  end
  local cwd = vim.fn.getcwd()
  vim.cmd.new({ mods = opts.smods })
  vim.fn.jobstart({ "codex" }, { term = true, cwd = cwd })
  vim.cmd.startinsert()
end, { desc = "現在の作業ディレクトリで Codex を開く" })

vim.keymap.set("n", "tax", "<Cmd>Codex<CR>", { desc = "Codex を横分割で開く" })
vim.keymap.set("n", "tav", "<Cmd>vertical Codex<CR>", { desc = "Codex を縦分割で開く" })
vim.keymap.set("n", "ta<Tab>", "<Cmd>tab Codex<CR>", { desc = "Codex を新しいタブで開く" })

-- Run window commands while still in Terminal-mode so BufLeave remembers it.
-- Map complete chords to keep a standalone Ctrl-W available to the shell.
local function map_wincmd(key, action)
  action = action or key
  vim.keymap.set("t", "<C-w>" .. key, function()
    vim.cmd.wincmd(action)
  end, { desc = "wincmd " .. action })
end

-- These commands accept either a plain or Ctrl-modified second key.
for _, key in ipairs({ "h", "j", "k", "l", "p", "t", "b", "r", "x", "s", "v", "n", "q", "o", "z", "_" }) do
  map_wincmd(key)
  map_wincmd("<C-" .. key .. ">", key)
end
for _, key in ipairs({ "w", "W", "P", "H", "J", "K", "L", "T", "R", "S", "c", "+", "-", "<", ">", "=", "|", "gt", "gT" }) do
  map_wincmd(key)
end
map_wincmd("O", "o")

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
    local status = vim.v.event.status
    if (vim.b[ev.buf].terminal_shell and status >= 0) or (vim.b[ev.buf].terminal_codex and status == 0) then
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
    -- TermClose may no longer have the job's argv.
    local argv = vim.api.nvim_get_chan_info(vim.bo[ev.buf].channel).argv or {}
    vim.b[ev.buf].terminal_shell = table.concat(argv, " ") == vim.o.shell
    vim.b[ev.buf].terminal_codex = vim.fs.basename(argv[1] or "") == "codex" and (#argv == 1 or argv[2] == "resume")
    vim.bo[ev.buf].scrollback = 100000
    vim.keymap.set("n", "<Up>", "[[", { buffer = ev.buf, remap = true, desc = "前のシェルプロンプトへ" })
    vim.keymap.set("n", "<Down>", "]]", { buffer = ev.buf, remap = true, desc = "次のシェルプロンプトへ" })
  end,
})
