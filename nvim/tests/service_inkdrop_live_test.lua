-- Run explicitly with NVIM_SERVICE_LIVE=1; never part of the offline suite.
if vim.env.NVIM_SERVICE_LIVE ~= "1" then
  print("service_inkdrop_live_test: skipped (set NVIM_SERVICE_LIVE=1)")
  return
end
-- Opt-in live test: creates and removes one temporary Inkdrop note.
vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local auth = require("kyoh86.lib.service.auth")
local http = require("kyoh86.lib.service.http")
local config = require("kyoh86.lib.service.config").get()
local function await(start)
  local done, err, value
  start(function(e, v)
    err, value, done = e, v, true
  end)
  assert(
    vim.wait(150000, function()
      return done
    end, 20),
    "Operation timed out"
  )
  return err, value
end
local err, username = await(function(cb)
  return auth.get(config.inkdrop.username, cb)
end)
assert(not err, err)
local err, password = await(function(cb)
  return auth.get(config.inkdrop.password, cb)
end)
assert(not err, err)
local headers = { Authorization = "Basic " .. vim.base64.encode(username .. ":" .. password), ["Content-Type"] = "application/json" }
local function request(method, path, body)
  return await(function(cb)
    return http.request({ url = config.inkdrop.url .. "/" .. path, method = method, headers = headers, body = body }, cb)
  end)
end
local id
local ok, failure = pcall(function()
  local e, r = request("GET", "books")
  assert(not e, e)
  local book
  for _, b in ipairs(r.data) do
    if b._id ~= "book:template" and b._id ~= "template" then
      book = b._id
      break
    end
  end
  assert(book, "No writable notebook available")
  e, r = request("POST", "notes", { doctype = "markdown", bookId = book, status = "none", share = "private", title = "dotfiles #200 temporary verification", body = "Temporary test note; removed automatically", tags = {}, pinned = true })
  assert(not e, e)
  assert(r.data.ok, "Creation failed")
  id = r.data.id
  e, r = request("POST", id, { _rev = "0-invalid", body = "Revision guard test" })
  print("Inkdrop stale revision response:", e or "accepted")
  local api = require("kyoh86.lib.service.api")
  e, r = await(function(cb)
    return api.request({ service = "inkdrop", id = id }, "read", nil, cb)
  end)
  assert(not e, e)
  local original = r.fields
  e, r = await(function(cb)
    return api.request({ service = "inkdrop", id = id }, "write", { original = original, fields = { title = original.title, body = "Updated by Lua client" } }, cb)
  end)
  assert(not e, e)
  local e, raw = request("GET", id)
  assert(not e, e)
  assert(raw.data.body == "Updated by Lua client")
  assert(raw.data.pinned == true and raw.data.share == "private", "Untouched field lost")
  print("Inkdrop temporary note Lua save and field preservation: succeeded")
end)
if id then
  local e, r = request("DELETE", id)
  print("Temporary note cleanup:", not e and r.data.ok and "succeeded" or "FAILED")
  if e then
    error(e)
  end
end
auth.clear()
assert(ok, failure)
