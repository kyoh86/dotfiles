local M = {}
local glaze = require("kyoh86.lib.glaze")
local password = require("kyoh86.lib.onepassword")
local async = require("kyoh86.lib.async_operation")

local pending, watched = {}, {}
local changed = "Secret reference changed; retry the operation"

function M.valid(ref)
  if type(ref) ~= "string" or ref:sub(1, 5) ~= "op://" or ref:find("[%c]") then
    return false
  end
  local parts = vim.split(ref:sub(6), "/", { plain = true })
  return (#parts == 3 or #parts == 4) and vim.iter(parts):all(function(part)
    return part ~= ""
  end)
end

function M.current(key, ref)
  return glaze.tryget(key) == ref
end

local function watch(key)
  if watched[key] then
    return
  end
  watched[key] = glaze.watch(key, function(value, old)
    if M.valid(old) and old ~= value then
      password.clear(old)
    end
    local flight = pending[key]
    if flight and flight.saving ~= key then
      flight.abort(changed)
    end
  end)
end

local function input(await, fail, label, previous)
  local ref = await(function(done)
    vim.ui.input({ prompt = label .. " (op://…): ", default = previous }, done)
  end)
  ref = ref and vim.trim(ref)
  if not ref or ref == "" then
    fail("Secret reference input cancelled")
  end
  return ref
end

local function verify(await, fail, field, ref, fresh)
  while true do
    local err = "Invalid secret reference (expected op://vault/item/field)"
    if M.valid(ref) then
      local value
      err, value = await(function(done)
        return password.get(ref, done, fresh)
      end)
      if not err then
        return { ref = ref, value = value }
      end
      if err == "Secret request cleared" then
        fail(err)
      end
    end
    local retry = await(function(done)
      vim.ui.select({ "参照を入力し直す", "中止" }, { prompt = field.label .. " — " .. err }, function(_, index)
        done(index == 1)
      end)
    end)
    if not retry then
      fail(err)
    end
    ref = input(await, fail, field.label, M.valid(ref) and ref or nil)
    fresh = true
  end
end

-- Collect all inputs before launching op. An Inkdrop password prompt can thus
-- be cancelled without reading the username or persisting a partial setup.
local function resolve(fields, configure, callback)
  local flight = pending[fields[1].key]
  if flight and (flight.configure ~= configure or not vim.deep_equal(fields, flight.fields)) then
    flight = nil
  end
  if not flight then
    for _, field in ipairs(fields) do
      if pending[field.key] then
        vim.schedule(function()
          callback("Reference input already in progress")
        end)
        return function() end
      end
      watch(field.key)
    end
    flight = { fields = fields, configure = configure, waiters = {} }
    for _, field in ipairs(fields) do
      pending[field.key] = flight
    end

    local function finish(err, result)
      if pending[fields[1].key] ~= flight then
        return
      end
      for _, field in ipairs(fields) do
        pending[field.key] = nil
      end
      for waiter in pairs(flight.waiters) do
        vim.schedule(function()
          if not flight.waiters[waiter] then
            return
          end
          if not err then
            for key, credential in pairs(result) do
              if not M.current(key, credential.ref) then
                waiter.callback(changed)
                return
              end
            end
          end
          waiter.callback(err, result)
        end)
      end
    end
    local cancel = async.run(function(await, fail)
      local candidates, result = {}, {}
      for _, field in ipairs(fields) do
        local stored = glaze.tryget(field.key)
        local prompt = configure or stored == nil
        candidates[field.key] = { ref = prompt and input(await, fail, field.label, M.valid(stored) and stored or nil) or stored, fresh = prompt }
      end
      for _, field in ipairs(fields) do
        local candidate = candidates[field.key]
        result[field.key] = verify(await, fail, field, candidate.ref, candidate.fresh)
      end
      for _, field in ipairs(fields) do
        local ref = result[field.key].ref
        if not M.current(field.key, ref) then
          flight.saving = field.key
          local ok = pcall(glaze.set, field.key, ref)
          flight.saving = nil
          if not ok then
            fail("Unable to save secret reference")
          end
        end
      end
      return result
    end, finish)
    flight.abort = function(err)
      cancel()
      finish(err)
    end
  end
  local waiter = { callback = callback }
  flight.waiters[waiter] = true
  return function()
    flight.waiters[waiter] = nil
    if not next(flight.waiters) and pending[fields[1].key] == flight then
      flight.abort("Secret request cancelled")
    end
  end
end

function M.read(fields, callback)
  return resolve(fields, false, callback)
end
local function single(key, label, configure, callback)
  return resolve({ { key = key, label = label } }, configure, function(err, result)
    callback(err, result and result[key] and result[key].ref)
  end)
end
function M.get(key, label, callback)
  return single(key, label, false, callback)
end
function M.configure(key, label, callback)
  return single(key, label, true, callback)
end
return M
