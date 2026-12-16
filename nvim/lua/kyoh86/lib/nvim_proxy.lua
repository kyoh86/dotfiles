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
  vim.env.NVIM_PROXY_URL = "http://127.0.0.1:" .. port
  vim.env.NVIM_SERVER_NAME = vim.v.servername
  connect()
  local timer = vim.fn.timer_start(2000, connect, { ["repeat"] = -1 })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    once = true,
    callback = function()
      vim.fn.timer_stop(timer)
      if channel then
        pcall(vim.fn.chanclose, channel)
      end
    end,
  })
end

return M
