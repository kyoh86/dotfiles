if vim.g.loaded_nvim_proxy == 1 then
  return
end
vim.g.loaded_nvim_proxy = 1

local port = vim.env.NVIM_PROXY_GO_PORT
if not port or port == "" then
  port = vim.env.NVIM_PROXY_GETREG_PORT
end
if not port or port == "" then
  port = "37125"
end
if not port:match("^[1-9]%d*$") or tonumber(port) > 65535 then
  vim.notify("Invalid Neovim proxy port: " .. port, vim.log.levels.WARN)
  port = "37125"
end
require("kyoh86.lib.nvim_proxy").connect(port)

local function denops_notify(method)
  vim.fn["denops#notify"]("nvim-proxy", method, {})
end

local function denops_request(method)
  if vim.fn.exists("*denops#request") == 0 then
    vim.notify("denops is not available", vim.log.levels.WARN, { title = "nvim-proxy" })
    return nil
  end
  local ok, data = pcall(vim.fn["denops#request"], "nvim-proxy", method, {})
  if not ok then
    vim.notify("nvim-proxy status unavailable", vim.log.levels.WARN, { title = "nvim-proxy" })
    return nil
  end
  return data
end

local function show_status()
  local status = denops_request("status")
  if type(status) ~= "table" then
    return
  end
  local service = status.service or {}
  if service.message then
    vim.api.nvim_echo({ { "nvim-proxy: " .. service.message } }, false, {})
  end
  local detail = service.detail or {}
  if type(detail.command) == "string" then
    vim.api.nvim_echo({ { ("service command: %s"):format(detail.command) } }, false, {})
    if type(detail.output) == "string" then
      if detail.output == "" then
        vim.api.nvim_echo({ { "  (no output)" } }, false, {})
      else
        for _, line in ipairs(vim.split(detail.output, "\n", { plain = true, trimempty = true })) do
          vim.api.nvim_echo({ { "  " .. line } }, false, {})
        end
      end
    end
  end
  local proxy = status.proxy or {}
  if proxy.message then
    vim.api.nvim_echo({ { proxy.message } }, false, {})
  end
  local routes = status.routes or {}
  vim.api.nvim_echo({ { ("routes: %d"):format(#routes) } }, false, {})
  for _, entry in ipairs(routes) do
    local pid = entry.pid or 0
    local route_map = entry.routes or {}
    for path, target in pairs(route_map) do
      vim.api.nvim_echo({ { ("- pid %s %s -> %s"):format(pid, path, target) } }, false, {})
    end
  end
end

local function show_log()
  local log = denops_request("log")
  if type(log) ~= "table" then
    return
  end
  local message = log.message or "log unavailable"
  vim.api.nvim_echo({ { ("nvim-proxy: %s"):format(message) } }, false, {})
  local detail = log.detail or {}
  if type(detail.command) == "string" then
    vim.api.nvim_echo({ { ("log command: %s"):format(detail.command) } }, false, {})
  end
  if type(detail.output) == "string" then
    if detail.output == "" then
      vim.api.nvim_echo({ { "  (no output)" } }, false, {})
    else
      for _, line in ipairs(vim.split(detail.output, "\n", { plain = true, trimempty = true })) do
        vim.api.nvim_echo({ { "  " .. line } }, false, {})
      end
    end
  end
end

vim.api.nvim_create_user_command("NvimProxyInstall", function()
  require("kyoh86.lib.nvim_proxy_install").install()
end, {})

vim.api.nvim_create_user_command("NvimProxyStart", function()
  denops_notify("start")
end, {})

vim.api.nvim_create_user_command("NvimProxyRestart", function()
  denops_notify("restart")
end, {})

vim.api.nvim_create_user_command("NvimProxyEnsure", function()
  denops_notify("ensure")
end, {})

vim.api.nvim_create_user_command("NvimProxyStatus", show_status, {})

vim.api.nvim_create_user_command("NvimProxyLog", show_log, {})
