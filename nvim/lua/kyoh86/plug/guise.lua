local inherited_address = vim.env.GUISE_ADDRESS

local commit_running = false
local function git_commit()
  if commit_running then
    vim.notify("git commit は実行中です", vim.log.levels.WARN)
    return
  end
  if not vim.env.GUISE_ADDRESS or not vim.env.EDITOR then
    vim.notify("コミットメッセージを開けません。:checkhealth guise で接続を確認してください", vim.log.levels.ERROR)
    return
  end

  local output = ""
  local job = vim.fn.jobstart({ "git", "commit" }, {
    -- The pre-commit hook needs a TTY and calls back into this editor.
    pty = true,
    cwd = vim.fn.getcwd(),
    env = { GIT_EDITOR = vim.env.EDITOR, TERM = "dumb" },
    stdout_buffered = true,
    on_stdout = function(_, lines)
      output = vim.trim(table.concat(lines, "\n"):gsub("\r\n", "\n"))
    end,
    on_exit = function(_, code)
      commit_running = false
      vim.notify(output ~= "" and output or ("git commit: exit " .. code), code == 0 and vim.log.levels.INFO or vim.log.levels.ERROR)
    end,
  })
  commit_running = job > 0
  if not commit_running then
    vim.notify("git commit を起動できませんでした", vim.log.levels.ERROR)
  end
end

local function open_commit(draft, apply_flag)
  local origin = vim.api.nvim_get_current_win()
  vim.cmd("noswapfile tabedit " .. vim.fn.fnameescape(draft))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "gitcommit"

  local function finish(cancel)
    if cancel then
      assert(vim.uv.fs_unlink(apply_flag))
    else
      vim.cmd.write()
    end
    vim.cmd.bwipeout({ args = { tostring(buf) }, bang = cancel })
    if vim.api.nvim_win_is_valid(origin) then
      vim.api.nvim_set_current_win(origin)
    end
  end
  vim.api.nvim_buf_create_user_command(buf, "Apply", function()
    finish(false)
  end, {})
  vim.api.nvim_buf_create_user_command(buf, "Cancel", function()
    finish(true)
  end, {})
  vim.keymap.set("n", "<leader>a", "<Cmd>Apply<CR>", { buffer = buf, desc = "コミットメッセージを確定する" })
  vim.keymap.set("n", "<leader>c", "<Cmd>Cancel<CR>", { buffer = buf, desc = "コミットを取り消す" })
end

return {
  "lambdalisue/vim-guise",
  init = function()
    vim.g["guise#disable_vim"] = true
    vim.g["guise#disable_editor"] = false
    vim.g.guise_edit_opener = "GuiseEdit"
  end,
  config = function()
    if vim.env.GUISE_ADDRESS and vim.env.GUISE_ADDRESS ~= inherited_address then
      local wrapper = assert(vim.api.nvim_get_runtime_file("scripts/guise-editor", false)[1])
      local prefix = wrapper:match("^[%w_./-]+$") and wrapper or vim.fn.shellescape(wrapper)
      vim.env.EDITOR = prefix .. " " .. vim.env.EDITOR
      vim.env.VISUAL = vim.env.EDITOR
    end
    vim.api.nvim_create_user_command("GitCommit", git_commit, { desc = "ステージ済みの変更をコミットする" })
    vim.keymap.set("n", "<leader>gcc", "<Cmd>GitCommit<CR>", { desc = "ステージ済みの変更をコミットする" })
    vim.api.nvim_create_user_command("GuiseEdit", function(opts)
      if opts.args:match("/%.nvim%-commit%.%w+$") then
        local flag = opts.args .. ".apply-on-close"
        if vim.uv.fs_stat(flag) then
          open_commit(opts.args, flag)
          return
        end
      end
      -- :tab drop can reuse the last empty window. Keep a tab to return to after :wq.
      if vim.fn.tabpagenr("$") == 1 and vim.fn.winlayout()[1] == "leaf" then
        vim.cmd.tabnew()
      end
      vim.cmd("noswapfile tab drop " .. vim.fn.fnameescape(opts.args))
    end, { complete = "file", nargs = 1 })
  end,
}
