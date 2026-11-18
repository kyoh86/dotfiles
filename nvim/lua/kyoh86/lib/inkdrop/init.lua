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
    local refs, resolved = {}, {}
    local function reference(key, label)
      local err, ref = await(function(done)
        return references.get(key, label, done)
      end)
      if err then
        fail(err)
      end
      resolved[key] = ref
      return ref
    end
    local function check_references()
      for key, ref in pairs(resolved) do
        if not references.current(key, ref) then
          fail("Secret reference changed; retry the operation")
        end
      end
    end
    local function secret(ref)
      check_references()
      refs[#refs + 1] = ref
      local err, value = await(function(done)
        return auth.get(ref, done)
      end)
      if err then
        fail(err)
      end
      return value
    end
    local base = M.config().url:gsub("/$", "")
    local authority = base:match("^https?://([^/]+)")
    if not authority or authority:find("[@?#]") or base:find("[?#\r\n]") then
      fail("Invalid Inkdrop URL")
    end
    -- Resolve both references before calling the CLI, so cancelling either input has no side effects.
    local username_ref = reference(M.username_key, "Inkdrop username reference")
    local password_ref = reference(M.password_key, "Inkdrop password reference")
    local username, password = secret(username_ref), secret(password_ref)
    local headers = { Accept = "application/json", ["Content-Type"] = "application/json", Authorization = "Basic " .. vim.base64.encode(username .. ":" .. password) }
    local function request(method, path, body)
      check_references()
      local err, response = await(function(done)
        return http.request({ url = base .. "/" .. path, method = method, headers = headers, body = body }, done)
      end)
      if err then
        if response and response.status == 401 then
          for _, ref in ipairs(refs) do
            auth.clear(ref)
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
