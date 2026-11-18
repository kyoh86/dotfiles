vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local docbase = require("kyoh86.lib.docbase.api")
local inkdrop = require("kyoh86.lib.inkdrop.api")
local function fail(message)
  error(message, 0)
end
local original = { title = "Title", body = "Body", scope = "private", draft = false, tags = {}, groups = {} }
local function post(value)
  return vim.tbl_extend("force", { id = 4 }, value)
end
local calls = {}
local remote = post(original)
local function request(method, path, body)
  calls[#calls + 1] = { method = method, path = path, body = body }
  if method == "PATCH" then
    assert(body.body == "Edited" and body.title == nil and body.notice == false)
    return post(vim.tbl_extend("force", original, { body = "Edited" }))
  elseif path:match("^posts%?") then
    return { posts = { remote }, meta = { next_page = vim.NIL } }
  elseif path == "posts/4" then
    return remote
  else
    error(path)
  end
end
assert(#docbase.run(request, {}, "posts", nil, fail) == 1)
local result = docbase.run(request, { id = "4" }, "read", nil, fail)
assert(vim.deep_equal(result.fields, original))
local changed = vim.tbl_extend("force", original, { body = "Edited" })
result = docbase.run(request, { id = "4" }, "write", { fields = changed, original = original }, fail)
assert(result.fields.body == "Edited")
remote = post(vim.tbl_extend("force", original, { body = "Remote" }))
assert(not pcall(docbase.run, request, { id = "4" }, "write", { fields = changed, original = original }, fail))
local note = { _id = "note:x", _rev = "1-x", title = "Title", body = "Body", tags = { "tag:a" }, status = "none", unknown = { keep = true } }
local writes = 0
local function note_request(method, path, body)
  assert(path == "note:x")
  if method == "GET" then
    return vim.deepcopy(note)
  end
  writes = writes + 1
  assert(body.unknown == nil and body._rev == "1-x")
  for key, value in pairs(body) do
    note[key] = value
  end
  return { ok = true, id = "note:x" }
end
inkdrop.run(note_request, { id = "note:x" }, "write", { fields = { title = "Changed", body = "Body" }, original = { title = "Title", body = "Body" } }, fail)
assert(note.title == "Changed" and note.unknown.keep)
inkdrop.run(note_request, { id = "note:x" }, "metadata", { action = "add_tag", value = "tag:b" }, fail)
assert(vim.deep_equal(note.tags, { "tag:a", "tag:b" }) and writes == 2)
assert(not pcall(inkdrop.run, note_request, { id = "note:x" }, "write", { fields = {}, original = {} }, fail))
-- Drive the real coroutine orchestration with asynchronous dummy transports.
package.loaded["kyoh86.lib.onepassword.references"] = {
  get = function(_, _, callback)
    vim.schedule(function()
      callback(nil, "op://dummy/item/token")
    end)
    return function() end
  end,
  current = function()
    return true
  end,
}
local clears = 0
package.loaded["kyoh86.lib.onepassword"] = {
  get = function(_, callback)
    vim.schedule(function()
      callback(nil, "dummy")
    end)
    return function() end
  end,
  clear = function()
    clears = clears + 1
  end,
}
local unauthorized = false
local denied = false
package.loaded["kyoh86.lib.http"] = {
  request = function(opts, callback)
    assert(opts.headers["X-DocBaseToken"] == "dummy")
    vim.schedule(function()
      if denied then
        callback("HTTP 403", { status = 403 })
      elseif unauthorized then
        callback("HTTP 401", { status = 401 })
      else
        callback(nil, { data = { posts = {}, meta = {} } })
      end
    end)
    return function() end
  end,
}
package.loaded["kyoh86.lib.docbase"] = nil
local api = require("kyoh86.lib.docbase")
local done
api.request({}, "posts", nil, function(err, data)
  assert(not err and #data == 0)
  done = true
end)
assert(vim.wait(1000, function()
  return done
end))
unauthorized, done = true, false
api.request({}, "posts", nil, function(err)
  assert(err == "HTTP 401")
  done = true
end)
assert(vim.wait(1000, function()
  return done
end) and clears == 1)
done, denied = false, true
api.request({}, "posts", nil, function(err)
  assert(err == "HTTP 403")
  done = true
end)
assert(vim.wait(1000, function()
  return done
end) and clears == 1)
local cancelled
local cancel = api.request({}, "posts", nil, function(err)
  assert(err == "Service operation cancelled")
  cancelled = true
end)
cancel()
assert(vim.wait(1000, function()
  return cancelled
end))
print("service_api_test: ok")
vim.cmd.quit()
