local M = {}
local auth = require("kyoh86.lib.onepassword")
local references = require("kyoh86.lib.onepassword.references")
local http = require("kyoh86.lib.http")
M.username_key = "onepassword.inkdrop.username"
M.password_key = "onepassword.inkdrop.password"
function M.config()
  return vim.tbl_extend("force", { url = "http://127.0.0.1:19840" }, vim.g.inkdrop or {})
end
function M.request(route, resource, payload, callback)
  return require("kyoh86.lib.async_operation").run(function(await, fail)
    local base = M.config().url:gsub("/$", "")
    local authority = base:match("^https?://([^/]+)")
    if not authority or authority:find("[@?#]") or base:find("[?#\r\n]") then
      fail("Invalid Inkdrop URL")
    end
    local err, credentials = await(function(done)
      return references.read({ { key = M.username_key, label = "Inkdrop username reference" }, { key = M.password_key, label = "Inkdrop password reference" } }, done)
    end)
    if err then
      fail(err)
    end
    local username, password = credentials[M.username_key].value, credentials[M.password_key].value
    local headers = { Accept = "application/json", ["Content-Type"] = "application/json", Authorization = "Basic " .. vim.base64.encode(username .. ":" .. password) }
    local function request(method, path, body)
      for key, credential in pairs(credentials) do
        if not references.current(key, credential.ref) then
          fail("Secret reference changed; retry the operation")
        end
      end
      local err, response = await(function(done)
        return http.request({ url = base .. "/" .. path, method = method, headers = headers, body = body }, done)
      end)
      if err then
        if response and response.status == 401 then
          for _, credential in pairs(credentials) do
            auth.clear(credential.ref)
          end
        end
        local uncertain = false
        fail(err, uncertain)
      end
      return response.data
    end
    return require("kyoh86.lib.inkdrop.api").run(request, route, resource, payload, fail)
  end, callback)
end
function M.setup()
  require("kyoh86.lib.inkdrop.document").setup()
  for name, key in pairs({ InkdropUsernameReference = M.username_key, InkdropPasswordReference = M.password_key }) do
    vim.api.nvim_create_user_command(name, function()
      references.configure(key, "Inkdrop secret reference", function(err)
        if err then
          vim.notify(err, vim.log.levels.WARN)
        end
      end)
    end, { desc = "Configure Inkdrop secret reference in glaze" })
  end
  vim.api.nvim_create_user_command("InkdropLogin", function()
    M.request({}, "notes", nil, function(err)
      vim.notify(err or "1Password authentication succeeded", err and vim.log.levels.ERROR or vim.log.levels.INFO)
    end)
  end, { desc = "Verify inkdrop credentials using 1Password references in glaze" })
end
return M
