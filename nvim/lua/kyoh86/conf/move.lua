vim.keymap.set("n", "-", "<Plug>(nvim-dir-up)", { desc = "親ディレクトリを開く" })

vim.api.nvim_create_autocmd("User", {
  group = vim.api.nvim_create_augroup("kyoh86.conf.directory", { clear = true }),
  pattern = "DirReadPost",
  -- dir.lua sets :bcd after rendering. Drop that override so the window's cwd applies.
  callback = vim.schedule_wrap(function(ev)
    local buf = ev.buf
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "directory" then
      local path = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(buf))
      if vim.fn.getcwd(-1, -1, buf) == path then
        vim.api.nvim_buf_call(buf, function()
          vim.cmd("noautocmd bcd!")
        end)
      end
    end
  end),
})

vim.keymap.set("n", "<leader>j9", "[(", { desc = "マッチしない開き括弧に移動する" })
vim.keymap.set("n", "<leader>j0", "])", { desc = "マッチしない閉じ括弧に移動する" })

vim.keymap.set("n", "<leader>jcN", "<cmd>cnfile<cr>", { desc = "Quickfixの次のファイルに移動する" })
vim.keymap.set("n", "<leader>jcn", "<cmd>cnext<cr>", { desc = "Quickfixの次の場所に移動する" })
vim.keymap.set("n", "<leader>jcp", "<cmd>cprevious<cr>", { desc = "Quickfixの前の場所に移動する" })
vim.keymap.set("n", "<leader>jcP", "<cmd>cpfile<cr>", { desc = "Quickfixの前のファイルに移動する" })

vim.keymap.set("n", "<leader>jlN", "<cmd>lnfile<cr>", { desc = "Locationの次のファイルに移動する" })
vim.keymap.set("n", "<leader>jln", "<cmd>lnext<cr>", { desc = "Locationの次の場所に移動する" })
vim.keymap.set("n", "<leader>jlp", "<cmd>lprevious<cr>", { desc = "Locationの前の場所に移動する" })
vim.keymap.set("n", "<leader>jlP", "<cmd>lpfile<cr>", { desc = "Locationの前のファイルに移動する" })

vim.keymap.set("n", "<leader>jbn", "<cmd>bnext<cr>", { desc = "次のバッファに移動する" })
vim.keymap.set("n", "<leader>jbp", "<cmd>bprevious<cr>", { desc = "前のバッファに移動する" })
vim.keymap.set("n", "<leader>jan", "<cmd>next<cr>", { desc = "次の引数に移動する" })
vim.keymap.set("n", "<leader>jap", "<cmd>previous<cr>", { desc = "前の引数に移動する" })
