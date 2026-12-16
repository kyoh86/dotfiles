local M = {}

-- GitHub PRの作成
function M.create_command(opts)
  local args = opts.fargs
  local exec = #args == 1 and { "gh", "pr", "new", "--title", args[1] } or { "gh", "pr", "new" }
  require("kyoh86.lib.pick").terminal(exec, nil, "new")
end

return M
