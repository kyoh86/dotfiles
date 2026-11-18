local M = {}
local client, previous
local function current()
  local config = require("kyoh86.lib.service.config").get()
  local options = { command = config.command, idle_ms = config.idle_ms, max_ms = config.max_ms, timeout_ms = config.timeout_ms }
  if not client or not vim.deep_equal(previous, options) then
    if client then
      client.close()
    end
    client = require("kyoh86.lib.service.secrets").new(options)
    previous = options
  end
  return client, config
end
function M.get(ref, callback)
  local store, config = current()
  if type(ref) ~= "string" or ref:match("^op://CONFIGURE/") then
    vim.schedule(function()
      callback("Configure the service secret reference in vim.g.service_documents")
    end)
    return function() end
  end
  local ok, cancel = pcall(store.get, config.account, ref, callback)
  if not ok then
    vim.schedule(function()
      callback("Configure 1Password account and secret references in vim.g.service_documents")
    end)
    return function() end
  end
  return cancel
end
function M.clear(ref)
  local store, config = current()
  if ref then
    store.clear(config.account, ref)
  else
    store.clear()
  end
end
function M.setup()
  vim.api.nvim_create_user_command("ServiceSecretsClear", function(args)
    M.clear(args.args ~= "" and args.args or nil)
  end, { nargs = "?", desc = "Clear cached service credentials (optional op:// reference)" })
end
return M
