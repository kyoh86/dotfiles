-- glaze stores references only. Secret values never enter this module.
local M = {}
local glaze = require("kyoh86.lib.glaze")
local password = require("kyoh86.lib.onepassword")
local pending, watched = {}, {}
local function valid(ref)
  if type(ref) ~= "string" or ref:sub(1, 5) ~= "op://" or ref:find("[%c]") then
    return false
  end
  local parts = vim.split(ref:sub(6), "/", { plain = true })
  return (#parts == 3 or #parts == 4) and vim.iter(parts):all(function(part)
    return part ~= ""
  end)
end

M.valid = valid
function M.current(key, ref)
  return glaze.tryget(key) == ref
end
local function finish(key, flight, err, ref)
  if pending[key] ~= flight then
    return
  end
  pending[key] = nil
  for _, waiter in ipairs(flight.waiters) do
    if waiter.active then
      vim.schedule(function()
        if not waiter.active then
          return
        end
        waiter.active = false
        if not err and glaze.tryget(key) ~= ref then
          waiter.callback("Secret reference changed; retry the operation")
        else
          waiter.callback(err, ref)
        end
      end)
    end
  end
end
local function watch(key)
  if watched[key] then
    return
  end
  watched[key] = glaze.watch(key, function(value, old)
    if valid(old) and old ~= value then
      password.clear(old)
    end
    local flight = pending[key]
    if flight then
      finish(key, flight, "Secret reference changed; retry the operation")
    end
  end)
end
local function resolve(key, label, force, callback)
  watch(key)
  local waiter = { callback = callback, active = true }
  local stored = glaze.tryget(key)
  if not force and stored ~= nil then
    vim.schedule(function()
      if not waiter.active then
        return
      end
      waiter.active = false
      if glaze.tryget(key) ~= stored then
        callback("Secret reference changed; retry the operation")
      elseif not valid(stored) then
        callback("Invalid secret reference; delete or reconfigure its glaze entry")
      else
        callback(nil, stored)
      end
    end)
  else
    local flight = pending[key]
    if flight then
      table.insert(flight.waiters, waiter)
    else
      flight = { waiters = { waiter } }
      pending[key] = flight
      vim.ui.input({ prompt = label .. " (op://…): ", default = force and valid(stored) and stored or nil }, function(input)
        if pending[key] ~= flight then
          return
        end
        if not vim.iter(flight.waiters):any(function(w)
          return w.active
        end) then
          pending[key] = nil
          return
        end
        local ref = input and vim.trim(input) or ""
        if ref == "" then
          finish(key, flight, "Secret reference input cancelled")
          return
        end
        if not valid(ref) then
          finish(key, flight, "Invalid secret reference (expected op://vault/item/field)")
          return
        end
        -- Remove flight before set: our own change must not invalidate this input.
        pending[key] = nil
        local ok = pcall(glaze.set, key, ref)
        pending[key] = flight
        finish(key, flight, not ok and "Unable to save secret reference" or nil, ok and ref or nil)
      end)
    end
  end
  return function()
    waiter.active = false
  end
end
function M.get(key, label, callback)
  return resolve(key, label, false, callback)
end
function M.configure(key, label, callback)
  return resolve(key, label, true, callback)
end
return M
