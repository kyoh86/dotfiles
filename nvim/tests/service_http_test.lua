vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local http = require("kyoh86.lib.service.http")
local system = vim.system
vim.system = function(args, opts, callback)
  if args[1] == "curl" then
    assert(vim.deep_equal(args, { "curl", "--disable", "--config", "-" }))
    assert(not table.concat(args, " "):find("dummy", 1, true))
  end
  return system(args, opts, callback)
end
local port
local server = vim.system({ "python3", "-u", "nvim/tests/service_http_fixture.py" }, {
  stdout = function(_, data)
    if data then
      port = tonumber(data)
    end
  end,
})
assert(vim.wait(2000, function()
  return port ~= nil
end))
local function request(path, opts)
  opts = opts or {}
  opts.url = "http://127.0.0.1:" .. port .. path
  local done, err, res
  http.request(opts, function(e, r)
    err, res, done = e, r, true
  end)
  assert(vim.wait(2000, function()
    return done
  end))
  return err, res
end
local ok, failure = pcall(function()
  for _, status in ipairs({ 401, 403, 302 }) do
    local err, res = request("/" .. status)
    assert(err == "HTTP " .. status and res.status == status)
  end
  local err = request("/write", { method = "POST", headers = { Authorization = "Bearer dummy" }, body = { text = 'line\n"quoted"\\end' } })
  assert(err == "HTTP 503")
  local _, res = request("/count")
  assert(res.data.writes == 1)
  err = request("/delay", { timeout_ms = 20 })
  assert(err == "HTTP request failed or timed out")
  local done
  local cancel = http.request({ url = "http://127.0.0.1:" .. port .. "/delay" }, function(e)
    assert(e == "HTTP request cancelled")
    done = true
  end)
  cancel()
  assert(vim.wait(2000, function()
    return done
  end))
end)
server:kill(15)
assert(ok, failure)
print("service_http_test: ok")
vim.cmd.quit()
