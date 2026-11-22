-- Real glaze persistence, dummy CLI/HTTP only. Never touches the user's cache.
vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local cache_dir = vim.fn.tempname()
local stdpath = vim.fn.stdpath
vim.fn.stdpath = function(kind)
  if kind == "cache" then
    return cache_dir
  end
  return stdpath(kind)
end
vim.g.onepassword = { command = "dummy-op", account = "dummy" }
local inputs, jobs, cli_count, http_count = {}, {}, 0, 0
vim.ui.input = function(opts, callback)
  inputs[#inputs + 1] = { opts = opts, callback = callback }
end
local next_choice, selections = 2, {}
vim.ui.select = function(items, opts, cb)
  assert(not opts.prompt:find("SECRET_VALUE_SENTINEL", 1, true))
  table.insert(selections, opts.prompt)
  cb(items[next_choice], next_choice)
  next_choice = 2
end
local cli_error, http_status, hold_cli
vim.system = function(argv, options, callback)
  assert(argv[1] == "dummy-op" and argv[2] == "read" and options.timeout == 120000)
  cli_count = cli_count + 1
  local job = {
    kill = function(self)
      self.killed = true
    end,
  }
  jobs[#jobs + 1] = job
  job.callback = callback
  if not hold_cli then
    vim.schedule(function()
      callback(cli_error and { code = 1, stderr = cli_error } or { code = 0, stdout = "SECRET_VALUE_SENTINEL\n" })
    end)
  end
  return job
end
package.loaded["kyoh86.lib.http"] = {
  request = function(opts, callback)
    http_count = http_count + 1
    assert(opts.headers.Authorization or opts.headers["X-DocBaseToken"])
    vim.schedule(function()
      if http_status then
        callback("HTTP " .. http_status, { status = http_status })
      elseif opts.url:find("api.docbase.io", 1, true) then
        callback(nil, { data = { posts = {}, meta = {} } })
      else
        callback(nil, { data = {} })
      end
    end)
    return function() end
  end,
}
local glaze = require("kyoh86.lib.glaze")
local refs = require("kyoh86.lib.onepassword.references")
local auth = require("kyoh86.lib.onepassword")
local docbase = require("kyoh86.lib.docbase")
local inkdrop = require("kyoh86.lib.inkdrop")
local function flush()
  vim.wait(10, function()
    return false
  end)
end
local function answer(value)
  flush()
  local input = table.remove(inputs, 1)
  assert(input)
  input.callback(value)
  flush()
end
local function wait_until(test)
  assert(vim.wait(1000, test))
end
local key, ref = "test.reference", "op://dummy/item/field"
local function check()
  assert(refs.valid("op://dummy/item/section/field"))
  assert(not refs.valid("op://dummy/item/too/many/segments"))
  assert(not refs.valid("op://dummy//field"))
  assert(not refs.valid("op://dummy/item/field\n"))
  -- Merely loading/setting up services must not prompt or execute a CLI.
  docbase.setup()
  inkdrop.setup()
  auth.setup()
  assert(#inputs == 0 and cli_count == 0 and http_count == 0)
  local delivered = {}
  local cancel = refs.get(key, "Dummy", function(err, value)
    assert(not err)
    delivered[#delivered + 1] = value
  end)
  refs.get(key, "Dummy", function(err, value)
    assert(not err)
    delivered[#delivered + 1] = value
  end)
  flush()
  assert(#inputs == 1)
  cancel()
  answer(ref)
  assert(#delivered == 1 and delivered[1] == ref and glaze.tryget(key) == ref)
  local done
  auth.get(ref, function(err, value)
    assert(not err and value == "SECRET_VALUE_SENTINEL")
    done = true
  end)
  wait_until(function()
    return done
  end)
  local before = cli_count
  done = false
  auth.get(ref, function(err)
    assert(not err)
    done = true
  end)
  wait_until(function()
    return done
  end)
  assert(cli_count == before)
  local bytes = table.concat(vim.fn.readfile(cache_dir .. "/kyoh86-glaze.json"), "\n")
  assert(bytes:find(ref, 1, true) and not bytes:find("SECRET_VALUE_SENTINEL", 1, true))
  local disk = require("kyoh86.lib.cache").new(cache_dir .. "/kyoh86-glaze.json")
  assert(disk:tryget(key) == ref)
  -- Explicitly replacing a reference invalidates the old secret cache.
  refs.configure(key, "Dummy", function(err)
    assert(not err)
  end)
  flush()
  assert(inputs[1].opts.default == ref)
  answer("op://dummy/item/new-field")
  done = false
  auth.get(ref, function(err)
    assert(not err)
    done = true
  end)
  wait_until(function()
    return done
  end)
  assert(cli_count == before + 2) -- validate new reference, then reload the invalidated old one
  -- Deleting/resetting references prompts again and invalidates cached credentials.
  refs.get(key, "Dummy", function(err)
    assert(not err)
  end)
  flush()
  glaze.del(key)
  local cancelled
  refs.get(key, "Dummy", function(err)
    assert(err:find("cancelled", 1, true))
    cancelled = true
  end)
  answer(nil)
  assert(cancelled and not glaze.has(key))
  refs.get(key, "Dummy", function(err)
    assert(err:find("Invalid", 1, true))
  end)
  answer("not a reference")
  assert(not glaze.has(key))
  refs.get(key, "Dummy", function(err)
    assert(err:find("cancelled", 1, true))
  end)
  answer("")
  assert(not glaze.has(key))
  glaze.set(key, "invalid stored reference")
  refs.get(key, "Dummy", function(err)
    assert(err:find("Invalid", 1, true))
  end)
  flush()
  assert(#inputs == 0 and glaze.tryget(key) == "invalid stored reference")
  glaze.del(key)
  -- External set while input is open wins; late input cannot overwrite it.
  refs.get(key, "Dummy", function(err)
    assert(err:find("changed", 1, true))
  end)
  flush()
  glaze.set(key, ref)
  flush()
  answer("op://dummy/item/stale")
  assert(glaze.tryget(key) == ref)
  -- Cancelling every waiter never persists the eventual input.
  local abandoned = refs.get("test.cancel", "Dummy", function()
    error("Cancelled callback ran")
  end)
  flush()
  abandoned()
  answer(ref)
  assert(not glaze.has("test.cancel"))
  -- Cancelling either Inkdrop reference must not execute the CLI or HTTP.
  before = cli_count
  local done
  inkdrop.request({}, "notes", nil, function(err)
    assert(err:find("cancelled", 1, true))
    done = true
  end)
  wait_until(function()
    return #inputs == 1
  end)
  answer(ref)
  wait_until(function()
    return #inputs == 1
  end)
  answer(nil)
  wait_until(function()
    return done
  end)
  assert(cli_count == before and http_count == 0)
  assert(not glaze.has(inkdrop.username_key) and not glaze.has(inkdrop.password_key))
  -- DocBase first-use input, persisted reuse, 401 invalidation, and 403 distinction.
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(not err)
    done = true
  end)
  wait_until(function()
    return #inputs == 1
  end)
  answer(ref)
  wait_until(function()
    return done
  end)
  before = cli_count
  http_status = 403
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(err == "HTTP 403")
    done = true
  end)
  wait_until(function()
    return done
  end)
  assert(cli_count == before and #inputs == 0)
  http_status = 401
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(err == "HTTP 401")
    done = true
  end)
  wait_until(function()
    return done
  end)
  assert(glaze.tryget(docbase.reference_key) == ref)
  cli_error = "item not found; SECRET_VALUE_SENTINEL"
  http_status = nil
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(err == "1Password item or field not found")
    done = true
  end)
  wait_until(function()
    return done
  end)
  assert(cli_count == before + 1 and #inputs == 0 and glaze.tryget(docbase.reference_key) == ref)
  cli_error = "authorization cancelled; SECRET_VALUE_SENTINEL"
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(err == "1Password approval cancelled or denied")
    done = true
  end)
  wait_until(function()
    return done
  end)
  assert(#inputs == 0 and glaze.tryget(docbase.reference_key) == ref)
  cli_error = nil
  -- Deletion during a CLI read cancels it; late output cannot repopulate the cache.
  auth.clear()
  hold_cli, done = true, false
  local http_before = http_count
  before = cli_count
  docbase.request({}, "posts", nil, function(err)
    assert(err:find("changed", 1, true))
    done = true
  end)
  wait_until(function()
    return cli_count == before + 1
  end)
  glaze.del(docbase.reference_key)
  assert(jobs[#jobs].killed)
  jobs[#jobs].callback({ code = 0, stdout = "SECRET_VALUE_SENTINEL" })
  wait_until(function()
    return done
  end)
  assert(http_count == http_before)
  hold_cli = false
  glaze.set(docbase.reference_key, ref)
  -- A failed replacement (including an explicitly re-entered, cached ref) preserves
  -- both the stored reference and its previously cached value.
  done = false
  auth.get(ref, function(err)
    assert(not err)
    done = true
  end)
  wait_until(function()
    return done
  end)
  for _, candidate in ipairs({ ref, "op://dummy/item/typo" }) do
    before = cli_count
    cli_error = "approval cancelled; SECRET_VALUE_SENTINEL"
    done = false
    refs.configure(docbase.reference_key, "DocBase", function(err)
      assert(err == "1Password approval cancelled or denied")
      done = true
    end)
    answer(candidate)
    wait_until(function()
      return done
    end)
    assert(cli_count == before + 1 and glaze.tryget(docbase.reference_key) == ref)
    done = false
    auth.get(ref, function(err)
      assert(not err)
      done = true
    end)
    wait_until(function()
      return done
    end)
    assert(cli_count == before + 1)
  end
  cli_error = nil
  -- A typo from a previous version can be repaired in the original service request.
  local typo = "op://dummy/item/typo"
  glaze.set(docbase.reference_key, typo)
  cli_error = "field not found; SECRET_VALUE_SENTINEL"
  next_choice = 1
  before = cli_count
  local requests_before = http_count
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(not err)
    done = true
  end)
  wait_until(function()
    return #inputs == 1
  end)
  assert(inputs[1].opts.default == typo and glaze.tryget(docbase.reference_key) == typo and http_count == requests_before)
  cli_error = nil
  answer(ref)
  wait_until(function()
    return done
  end)
  assert(cli_count == before + 2 and http_count == requests_before + 1 and glaze.tryget(docbase.reference_key) == ref)
  -- No transient glaze write while a first-use read is pending or when it fails.
  local newkey = "test.first"
  hold_cli = true
  before = cli_count
  done = false
  refs.get(newkey, "Dummy", function(err)
    assert(err == "1Password request timed out")
    done = true
  end)
  answer(typo)
  assert(cli_count == before + 1 and not glaze.has(newkey))
  jobs[#jobs].callback({ code = 124 })
  wait_until(function()
    return done
  end)
  assert(not glaze.has(newkey))
  -- Discard a late success after all callers have cancelled a candidate read.
  local stop = refs.get(newkey, "Dummy", function()
    error("Cancelled validation delivered")
  end)
  answer(typo)
  stop()
  assert(jobs[#jobs].killed)
  jobs[#jobs].callback({ code = 0, stdout = "SECRET_VALUE_SENTINEL" })
  flush()
  assert(not glaze.has(newkey))
  hold_cli = false
  -- Service-specific commands replace only their own reference keys.
  vim.cmd.InkdropUsernameReference()
  answer("op://dummy/item/username")
  vim.cmd.InkdropPasswordReference()
  answer("op://dummy/item/password")
  assert(glaze.tryget(inkdrop.username_key) == "op://dummy/item/username")
  assert(glaze.tryget(inkdrop.password_key) == "op://dummy/item/password")
  -- Exercise both notification paths with the refs actually used in the failed request.
  local old_notify, message = vim.notify, nil
  vim.notify = function(text, level)
    assert(level == vim.log.levels.ERROR)
    message = text
  end
  http_status = 401
  vim.cmd.InkdropLogin()
  wait_until(function()
    return message ~= nil
  end)
  assert(message:find("HTTP 401", 1, true))
  assert(message:match("ユーザー名: op://dummy/item/username[^\n]*:InkdropUsernameReference"))
  assert(message:match("パスワード: op://dummy/item/password[^\n]*:InkdropPasswordReference"))
  assert(message:find(":InkdropLogin", 1, true) and not message:find("同じフィールド", 1, true))
  assert(not message:find("SECRET_VALUE_SENTINEL", 1, true))

  glaze.set(inkdrop.password_key, "op://dummy/item/username")
  local picker = require("kyoh86.lib.pick")
  local old_start = picker.start
  picker.start = function(_, source)
    source(function(items)
      assert(#items == 0)
    end)
  end
  message = nil
  require("kyoh86.lib.inkdrop.picker").notes()
  wait_until(function()
    return message ~= nil
  end)
  assert(message:find("同じフィールド", 1, true) and message:find("パスワード: op://dummy/item/username", 1, true))
  assert(not message:find("SECRET_VALUE_SENTINEL", 1, true))
  picker.start = old_start

  http_status, message = 403, nil
  vim.cmd.InkdropLogin()
  wait_until(function()
    return message ~= nil
  end)
  assert(message == "HTTP 403")
  http_status, vim.notify = nil, old_notify
  vim.cmd.DocbaseSecretReference()
  answer(ref)
  assert(glaze.tryget(docbase.reference_key) == ref)
  -- GlazeDelete/GlazeReset go through the same mutation notifications.
  vim.cmd.runtime("lua/kyoh86/conf/glaze.lua")
  vim.cmd("GlazeDelete " .. docbase.reference_key)
  done = false
  docbase.request({}, "posts", nil, function(err)
    assert(not err)
    done = true
  end)
  wait_until(function()
    return #inputs == 1
  end)
  answer(ref)
  wait_until(function()
    return done
  end)
  vim.cmd.GlazeReset()
  assert(not glaze.has(docbase.reference_key))
  bytes = table.concat(vim.fn.readfile(cache_dir .. "/kyoh86-glaze.json"), "\n")
  assert(not bytes:find("SECRET_VALUE_SENTINEL", 1, true))
  print("onepassword_references_test: ok")
end
local ok, err = xpcall(check, debug.traceback)
auth.clear()
vim.fn.delete(cache_dir, "rf")
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd.cquit()
end
vim.cmd("qa!")
