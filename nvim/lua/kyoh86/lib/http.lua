-- curl reads configuration (including headers/body) from stdin, never argv/files.
local M = {}
local function quoted(value)
  assert(type(value) == "string" and not value:find("%z"), "Invalid HTTP configuration value")
  return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\r", "\\r"):gsub("\n", "\\n"):gsub("\t", "\\t") .. '"'
end
function M.request(opts, callback)
  assert(type(opts.url) == "string" and opts.url:match("^https?://"), "Invalid HTTP URL")
  local lines = { "silent", "show-error", 'proto = "=http,https"', "retry = 0", "max-redirs = 0", "connect-timeout = 10", "max-time = " .. tostring((opts.timeout_ms or 30000) / 1000), "url = " .. quoted(opts.url), "request = " .. quoted(opts.method or "GET"), 'write-out = "\\n%{http_code}"' }
  if opts.noproxy then
    lines[#lines + 1] = "noproxy = " .. quoted(opts.noproxy)
  end
  for name, value in pairs(opts.headers or {}) do
    assert(name:match("^[%w-]+$") and not value:find("[\r\n]"), "Invalid HTTP header")
    lines[#lines + 1] = "header = " .. quoted(name .. ": " .. value)
  end
  if opts.body then
    lines[#lines + 1] = "data-binary = " .. quoted(vim.json.encode(opts.body))
  end
  local finished = false
  local function finish(err, response)
    if finished then
      return
    end
    finished = true
    callback(err, response)
  end
  local ok, job = pcall(vim.system, { opts.command or "curl", "--disable", "--config", "-" }, { stdin = table.concat(lines, "\n") .. "\n", timeout = (opts.timeout_ms or 30000) + 1000 }, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        finish("HTTP request failed or timed out")
        return
      end
      local body, status = (result.stdout or ""):match("^(.*)\n(%d%d%d)$")
      status = tonumber(status)
      if not status then
        finish("Invalid HTTP response")
        return
      end
      if status < 200 or status >= 300 then
        finish("HTTP " .. status, { status = status })
        return
      end
      local decoded
      if body ~= "" then
        local valid
        valid, decoded = pcall(vim.json.decode, body)
        if not valid then
          finish("Invalid JSON response", { status = status })
          return
        end
      end
      finish(nil, { status = status, data = decoded })
    end)
  end)
  if not ok then
    vim.schedule(function()
      finish("Unable to start HTTP client")
    end)
  end
  return function()
    if finished then
      return
    end
    if ok then
      job:kill(15)
    end
    vim.schedule(function()
      finish("HTTP request cancelled")
    end)
  end
end
return M
