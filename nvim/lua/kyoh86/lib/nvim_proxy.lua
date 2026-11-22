-- Opt-in during the migration. The channel is owned by this Neovim process.
local M = {}

function M.connect(port)
  local uid = vim.uv.getuid()
  local dir = vim.fs.joinpath(vim.env.XDG_RUNTIME_DIR or "/tmp", "nvim-proxy-" .. uid)
  local socket = vim.fs.joinpath(dir, port .. ".sock")
  local channel
  local function connect()
    if channel and vim.api.nvim_get_chan_info(channel).id then
      return
    end
    local info = vim.uv.fs_lstat(dir)
    if not info or info.type ~= "directory" or info.uid ~= uid or info.mode % 512 ~= 448 then
      return
    end
    local ok, id = pcall(vim.fn.sockconnect, "pipe", socket, { rpc = true })
    channel = ok and id > 0 and id or nil
  end

  local pid = tostring(vim.fn.getpid())
  vim.env.NVIM_PID = pid
  local pane = vim.env.TMUX and (vim.env.TMUX_PANE or ""):match("^%%%d+$")
  if pane then
    vim.system({ "tmux", "set-environment", "-t", pane, "NVIM_PID", pid, ";", "set-option", "-p", "-t", pane, "@nvim_proxy_pid", pid })
  end
  connect()
  local timer = vim.fn.timer_start(2000, connect, { ["repeat"] = -1 })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    once = true,
    callback = function()
      vim.fn.timer_stop(timer)
      if channel then
        pcall(vim.fn.chanclose, channel)
      end
      if pane then
        vim.system({ "tmux", "if-shell", "-F", "-t", pane, "#{==:#{@nvim_proxy_pid}," .. pid .. "}", "set-option -pu -t " .. pane .. " @nvim_proxy_pid" }):wait(500)
      end
    end,
  })
end

return M
