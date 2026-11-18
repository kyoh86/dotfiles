local M = {}
local auth = require("kyoh86.lib.service.auth")
local http = require("kyoh86.lib.service.http")

-- Each operation has its own coroutine; waiting never blocks Neovim's event loop.
function M.request(route, resource, payload, callback)
  local cancelled, finished, cancel_current = false, false
  local function finish(err, result)
    if finished then
      return
    end
    finished = true
    callback(err, result)
  end
  local thread
  local function resume(...)
    if cancelled or finished then
      return
    end
    local ok, err = coroutine.resume(thread, ...)
    if not ok then
      finish(type(err) == "table" and err.message or "Service operation failed", type(err) == "table" and { uncertain = err.uncertain } or nil)
    end
  end
  local function fail(message, uncertain)
    error({ message = message, uncertain = uncertain }, 0)
  end
  local function await(start)
    cancel_current = start(function(...)
      resume(...)
    end)
    return coroutine.yield()
  end
  thread = coroutine.create(function()
    local config = require("kyoh86.lib.service.config").get()
    local refs, headers, base = {}, { Accept = "application/json", ["Content-Type"] = "application/json" }
    local function secret(ref)
      refs[#refs + 1] = ref
      local err, value = await(function(done)
        return auth.get(ref, done)
      end)
      if err then
        fail(err)
      end
      return value
    end
    if route.service == "docbase" then
      local domain = route.domain or config.docbase.domain
      if not domain:match("^[%w-]+$") then
        fail("Invalid DocBase domain")
      end
      base = "https://api.docbase.io/teams/" .. domain
      headers["X-DocBaseToken"] = secret(config.docbase.token)
    elseif route.service == "inkdrop" then
      base = config.inkdrop.url:gsub("/$", "")
      local authority = base:match("^https?://([^/]+)")
      if not authority or authority:find("[@?#]") or base:find("[?#\r\n]") then
        fail("Invalid Inkdrop URL")
      end
      local username, password = secret(config.inkdrop.username), secret(config.inkdrop.password)
      headers.Authorization = "Basic " .. vim.base64.encode(username .. ":" .. password)
    else
      fail("Unknown service")
    end
    local function request(method, path, body)
      local err, response = await(function(done)
        return http.request({ url = base .. "/" .. path, method = method, headers = headers, body = body }, done)
      end)
      if err then
        -- 403 may mean read-only/insufficient permissions; do not treat it as expired auth.
        if response and response.status == 401 then
          for _, ref in ipairs(refs) do
            auth.clear(ref)
          end
        end
        local uncertain = route.service == "docbase" and resource == "write" and not route.id and method == "POST" and path == "posts" and (not response or response.status >= 500 or response.status < 300)
        fail(err, uncertain)
      end
      return response.data
    end
    local result = require("kyoh86.lib.service." .. route.service).run(request, route, resource, payload, fail)
    finish(nil, result)
  end)
  vim.schedule(resume)
  return function()
    if finished then
      return
    end
    cancelled = true
    if cancel_current then
      cancel_current()
    end
    vim.schedule(function()
      finish("Service operation cancelled")
    end)
  end
end
return M
