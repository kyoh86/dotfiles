-- The channel belongs to this editor. The HTTP service is shared by all sessions.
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
  vim.env.NVIM_PROXY_URL = "http://127.0.0.1:37125"
  vim.env.NVIM_SERVER_NAME = vim.v.servername
  local pane = vim.env.TMUX and (vim.env.TMUX_PANE or ""):match("^%%%d+$")
  if pane then
    local args = { "tmux" }
    for _, name in ipairs({ "NVIM_PID", "NVIM_PROXY_URL", "NVIM_SERVER_NAME" }) do
      vim.list_extend(args, { "set-environment", "-t", pane, name, vim.env[name], ";" })
    end
    vim.list_extend(args, { "set-option", "-p", "-t", pane, "@nvim_proxy_pid", pid })
    vim.system(args):wait()
  end
  vim.api.nvim_create_autocmd("User", {
    pattern = "DenopsClosed",
    callback = function()
      vim.g.nvim_proxy_rpc_port = nil
      vim.g.nvim_proxy_dirty_bufs_port = nil
    end,
  })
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
        local args = { "tmux", "if-shell", "-F", "-t", pane, "#{==:#{@nvim_proxy_pid}," .. pid .. "}", "set-option -pu -t " .. pane .. " @nvim_proxy_pid" }
        vim.list_extend(args, { ";", "if-shell", "-F", "-t", pane, "#{==:#{NVIM_PID}," .. pid .. "}", ("set-environment -u -t %s NVIM_PID ; set-environment -u -t %s NVIM_SERVER_NAME"):format(pane, pane) })
        vim.system(args):wait(500)
      end
    end,
  })
end

return M
