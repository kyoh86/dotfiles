vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local now, calls, jobs = 0, 0, {}
local client = require("kyoh86.lib.onepassword.secrets").new({
  clock = function()
    return now
  end,
  idle_ms = 10,
  max_ms = 25,
  spawn = function(args, options, callback)
    calls = calls + 1
    assert(args[2] == "read" and options.timeout == 120000)
    local job = {
      callback = callback,
      kill = function(self)
        self.killed = true
      end,
    }
    jobs[#jobs + 1] = job
    return job
  end,
})
local ref = "op://dummy/item/password"
local function flush()
  vim.wait(5, function()
    return false
  end)
end
local values, errors = {}, {}
local function receive(err, value)
  if err then
    errors[#errors + 1] = err
  else
    values[#values + 1] = value
  end
end
client.get("account", ref, receive)
client.get("account", ref, receive)
assert(calls == 1)
jobs[1].callback({ code = 0, stdout = "dummy\n" })
flush()
assert(#values == 2 and values[1] == "dummy")
now = 8
client.get("account", ref, receive)
flush()
assert(calls == 1)
now = 16
client.get("account", ref, receive)
flush()
assert(calls == 1)
now = 24
client.get("account", ref, receive)
flush()
assert(calls == 1)
now = 26
client.get("account", ref, receive)
assert(calls == 2)
client.clear()
jobs[2].callback({ code = 0, stdout = "stale" })
flush()
assert(#errors == 1 and #values == 5)
local cancel = client.get("account", ref, receive)
cancel()
assert(jobs[3].killed)
jobs[3].callback({ code = 0, stdout = "cancelled" })
flush()
client.get("account", ref, receive)
jobs[4].callback({ code = 1, stdout = "secret", stderr = "secret" })
flush()
assert(not errors[#errors]:find("secret", 1, true))
client.get("account", ref, receive)
jobs[5].callback({ code = 0, stdout = "dummy" })
flush()
client.get("account", ref, receive)
client.clear("account", ref)
flush()
assert(#errors == 3)
client.get("other", ref, receive)
assert(calls == 6)
client.close()
jobs[6].callback({ code = 0, stdout = "late" })
flush()
assert(#values == 6)
print("service_secrets_test: ok")
vim.cmd.quit()
