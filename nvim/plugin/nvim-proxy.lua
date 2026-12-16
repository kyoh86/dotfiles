if vim.g.loaded_nvim_proxy == 1 then
  return
end
vim.g.loaded_nvim_proxy = 1

local service = require("kyoh86.lib.nvim_proxy_service")
local port = vim.env.NVIM_PROXY_GO_PORT
if not port or port == "" then
  port = vim.env.NVIM_PROXY_GETREG_PORT
end
if not port or port == "" then
  port = service.port
end
if not port:match("^[1-9]%d*$") or tonumber(port) > 65535 then
  vim.notify("Invalid Neovim proxy port: " .. port, vim.log.levels.WARN)
  port = service.port
end
require("kyoh86.lib.nvim_proxy").connect(port)
vim.env.NVIM_MCP_PROXY_URL = "http://127.0.0.1:" .. service.mcp_port .. "/mcp"

local function lifecycle(action)
  return function()
    require("kyoh86.lib.nvim_proxy_install")[action]()
  end
end

for _, name in ipairs({ "Install", "Update", "Uninstall" }) do
  vim.api.nvim_create_user_command("NvimProxy" .. name, lifecycle(name:lower()), {})
end
for _, action in ipairs({ "Start", "Restart" }) do
  vim.api.nvim_create_user_command("NvimProxy" .. action, function()
    service.control(action:lower())
  end, {})
end
vim.api.nvim_create_user_command("NvimProxyEnsure", function()
  service.ensure()
end, {})
vim.api.nvim_create_user_command("NvimProxyStatus", function()
  local lines = {}
  local function add(message)
    table.insert(lines, message)
  end
  service.report({
    ok = add,
    info = add,
    warn = function(message)
      add("WARNING: " .. message)
    end,
  })
  vim.api.nvim_echo({ { table.concat(lines, "\n") } }, true, {})
end, {})
vim.api.nvim_create_user_command("NvimProxyLog", function()
  vim.api.nvim_echo({ { service.log() } }, true, {})
end, {})

-- A separate development port has its own proxy and no managed services.
if vim.g.nvim_proxy_autostart ~= 0 and port == service.port then
  local function ensure()
    service.ensure()
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(ensure)
  else
    vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = ensure })
  end
end
