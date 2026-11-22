local M = {}
local client, previous
local function current()
  local config = require("kyoh86.lib.onepassword.config").get()
  local options = { command = config.command, idle_ms = config.idle_ms, max_ms = config.max_ms, timeout_ms = config.timeout_ms }
  if not client or not vim.deep_equal(previous, options) then
    if client then
      client.close()
    end
    client = require("kyoh86.lib.onepassword.secrets").new(options)
    previous = options
  end
  return client, config
end
function M.get(ref, callback, fresh)
  local store, config = current()
  local ok, cancel = pcall(store.get, config.account, ref, callback, fresh)
  if not ok then
    vim.schedule(function()
      callback("Invalid 1Password account or reference; check vim.g.onepassword and glaze")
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
