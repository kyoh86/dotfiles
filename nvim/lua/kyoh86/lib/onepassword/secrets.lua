-- Secrets live only in this module's memory. Never include CLI output in errors.
local M = {}

function M.new(opts)
  opts = vim.tbl_extend("force", { command = "op", idle_ms = 600000, max_ms = 3600000, timeout_ms = 120000 }, opts or {})
  assert(type(opts.command) == "string" and opts.command ~= "", "Invalid 1Password command")
  for _, name in ipairs({ "idle_ms", "max_ms", "timeout_ms" }) do
    assert(type(opts[name]) == "number" and opts[name] > 0, "Invalid " .. name)
  end
  local cache, pending, generations = {}, {}, {}
  local epoch = 0
  local clock = opts.clock or function()
    return vim.uv.hrtime() / 1000000
  end
  local spawn = opts.spawn or vim.system
  local client = {}
  local function key(account, ref)
    assert(type(account) == "string" and account ~= "", "1Password account is required")
    assert(type(ref) == "string" and ref:match("^op://[^/]+/[^/]+/.+"), "Invalid 1Password reference")
    return account .. "\0" .. ref
  end
  local function stop(k, message)
    cache[k] = nil
    generations[k] = (generations[k] or 0) + 1
    local flight = pending[k]
    if not flight then
      return
    end
    pending[k] = nil
    if flight.job then
      flight.job:kill(15)
    end
    for _, waiter in ipairs(flight.waiters) do
      if waiter.active then
        waiter.active = false
        vim.schedule(function()
          waiter.callback(message)
        end)
      end
    end
  end
  function client.clear(account, ref)
    if account or ref then
      stop(key(account, ref), "Secret request cleared")
    else
      epoch = epoch + 1
      local keys = vim.tbl_keys(vim.tbl_extend("force", cache, pending))
      for _, k in ipairs(keys) do
        stop(k, "Secret request cleared")
      end
    end
  end
  function client.get(account, ref, callback)
    local k, now = key(account, ref), clock()
    local waiter = { callback = callback, active = true }
    local function deliver(err, value)
      if waiter.active then
        waiter.active = false
        callback(err, value)
      end
    end
    local entry = cache[k]
    if entry and now - entry.used < opts.idle_ms and now - entry.created < opts.max_ms then
      entry.used = now
      local value = entry.value
      local generation, current_epoch = generations[k], epoch
      vim.schedule(function()
        if generations[k] ~= generation or epoch ~= current_epoch then
          deliver("Secret request cleared")
        else
          deliver(nil, value)
        end
      end)
    else
      cache[k] = nil
      local flight = pending[k]
      if flight then
        table.insert(flight.waiters, waiter)
      else
        flight = { waiters = { waiter } }
        pending[k] = flight
        local ok, job = pcall(spawn, { opts.command, "read", "--account", account, "--", ref }, { text = true, timeout = opts.timeout_ms }, function(result)
          vim.schedule(function()
            if pending[k] ~= flight then
              return
            end
            pending[k] = nil
            local value = result.code == 0 and (result.stdout or ""):gsub("\r?\n$", "") or nil
            local err
            if not value or value == "" then
              local detail = (result.stderr or ""):lower()
              if result.code == 124 then
                err = "1Password request timed out"
              elseif detail:find("cancel", 1, true) or detail:find("denied", 1, true) or detail:find("reject", 1, true) then
                err = "1Password approval cancelled or denied"
              elseif detail:find("not found", 1, true) or detail:find("could not find", 1, true) or detail:find("isn't an item", 1, true) or detail:find("isn't a field", 1, true) then
                err = "1Password item or field not found"
              else
                err = "1Password read failed; check the CLI sign-in and reference"
              end
              value = nil
            end
            if value then
              local time = clock()
              cache[k] = { value = value, created = time, used = time }
            end
            for _, w in ipairs(flight.waiters) do
              if w.active then
                w.active = false
                w.callback(err, value)
              end
            end
          end)
        end)
        if ok then
          flight.job = job
        else
          stop(k, "Unable to start 1Password CLI")
        end
      end
    end
    return function()
      if not waiter.active then
        return
      end
      waiter.active = false
      local flight = pending[k]
      if flight and not vim.iter(flight.waiters):any(function(w)
        return w.active
      end) then
        stop(k, "Secret request cancelled")
      end
    end
  end
  -- Remove expired values even when no subsequent request is made.
  local timer = vim.uv.new_timer()
  timer:start(math.min(opts.idle_ms, opts.max_ms, 1000), math.min(opts.idle_ms, opts.max_ms, 1000), function()
    local now = clock()
    for k, entry in pairs(cache) do
      if now - entry.used >= opts.idle_ms or now - entry.created >= opts.max_ms then
        cache[k] = nil
      end
    end
  end)
  timer:unref()
  function client.close()
    client.clear()
    if not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end
  return client
end
return M
