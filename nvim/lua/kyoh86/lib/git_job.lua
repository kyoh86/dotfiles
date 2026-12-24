local running_git

return function(subcommand, args, cwd)
  if running_git then
    vim.notify("git " .. running_git .. " は実行中です", vim.log.levels.WARN)
    return
  end
  local commit = subcommand == "commit"
  if commit and not args and (not vim.env.GUISE_ADDRESS or not vim.env.EDITOR) then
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
  local job = vim.fn.jobstart(vim.list_extend({ "git", subcommand }, args or {}), {
    -- Only the pre-commit hook needs a TTY. Push and pull can use Guise's askpass.
    pty = commit,
    stdin = commit and "pipe" or "null",
    cwd = cwd or vim.fn.getcwd(),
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
