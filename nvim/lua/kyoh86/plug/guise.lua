local inherited_address = vim.env.GUISE_ADDRESS

local function git_subcommands(prefix)
  return vim.tbl_filter(function(name)
    return vim.startswith(name, prefix)
  end, { "commit", "pull", "push" })
end

local running_git
local function run_git(opts)
  local matches = git_subcommands(opts.args)
  if #matches ~= 1 then
    vim.notify("使い方: :Git commit | pull | push", vim.log.levels.WARN)
    return
  end
  local subcommand = matches[1]
  if running_git then
    vim.notify("git " .. running_git .. " は実行中です", vim.log.levels.WARN)
    return
  end
  local commit = subcommand == "commit"
  if commit and (not vim.env.GUISE_ADDRESS or not vim.env.EDITOR) then
    vim.notify("コミットメッセージを開けません。:checkhealth guise で接続を確認してください", vim.log.levels.ERROR)
    return
  end

  local output = {}
  local function collect(_, lines)
    local message = vim.trim(table.concat(lines, "\n"):gsub("\r\n", "\n"))
    if message ~= "" then
      table.insert(output, message)
    end
  end
  local job = vim.fn.jobstart({ "git", subcommand }, {
    -- Only the pre-commit hook needs a TTY. Push and pull can use Guise's askpass.
    pty = commit,
    stdin = commit and "pipe" or "null",
    cwd = vim.fn.getcwd(),
    env = { GIT_EDITOR = vim.env.EDITOR, TERM = "dumb", GIT_TERMINAL_PROMPT = not commit and "0" or nil },
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = collect,
    on_stderr = collect,
    on_exit = function(_, code)
      running_git = nil
      local message = #output > 0 and table.concat(output, "\n") or ("git %s: exit %d"):format(subcommand, code)
      vim.notify(message, code == 0 and vim.log.levels.INFO or vim.log.levels.ERROR)
      if subcommand == "pull" then
        vim.cmd.checktime()
      end
    end,
  })
  if job > 0 then
    running_git = subcommand
  else
    vim.notify("git " .. subcommand .. " を起動できませんでした", vim.log.levels.ERROR)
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
    vim.api.nvim_create_user_command("Git", run_git, { nargs = 1, complete = git_subcommands, desc = "Git の commit・pull・push を実行する" })
    vim.api.nvim_create_user_command("GitCommit", "Git commit", { desc = "ステージ済みの変更をコミットする" })
    vim.keymap.set("n", "<leader>gcc", "<Cmd>Git commit<CR>", { desc = "ステージ済みの変更をコミットする" })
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
