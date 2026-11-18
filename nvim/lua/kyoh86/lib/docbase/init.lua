local M = {}
local auth = require("kyoh86.lib.onepassword")
local references = require("kyoh86.lib.onepassword.references")
local http = require("kyoh86.lib.http")
M.reference_key = "onepassword.docbase.token"
function M.config()
  return vim.tbl_extend("force", { domain = "wacul" }, vim.g.docbase or {})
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
    local config = M.config()
    local domain = route.domain or config.domain
    if type(domain) ~= "string" or not domain:match("^[%w-]+$") then
      fail("Invalid DocBase domain")
    end
    local ref = reference(M.reference_key, "DocBase API token reference")
    local token = secret(ref)
    local base = "https://api.docbase.io/teams/" .. domain
    local headers = { Accept = "application/json", ["Content-Type"] = "application/json", ["X-DocBaseToken"] = token }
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
        local uncertain = resource == "write" and not route.id and method == "POST" and path == "posts" and (not response or response.status >= 500 or response.status < 300)
        fail(err, uncertain)
      end
      return response.data
    end
    return require("kyoh86.lib.docbase.api").run(request, route, resource, payload, fail)
  end, callback)
end
function M.setup()
  require("kyoh86.lib.docbase.document").setup()
  vim.api.nvim_create_user_command("DocbaseSecretReference", function()
    references.configure(M.reference_key, "DocBase API token reference", function(err)
      if err then
        vim.notify(err, vim.log.levels.WARN)
      end
    end)
  end, { desc = "Configure DocBase API token reference in glaze" })
  vim.api.nvim_create_user_command("DocbaseLogin", function()
    M.request({}, "posts", nil, function(err)
      vim.notify(err or "1Password authentication succeeded", err and vim.log.levels.ERROR or vim.log.levels.INFO)
    end)
  end, { desc = "Verify docbase credentials using 1Password references in glaze" })
end
return M
