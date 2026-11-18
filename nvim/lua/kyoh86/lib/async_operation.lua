local M = {}

function M.run(operation, callback)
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
      local args = { n = select("#", ...), ... }
      vim.schedule(function()
        resume(unpack(args, 1, args.n))
      end)
    end)
    return coroutine.yield()
  end
  thread = coroutine.create(function()
    finish(nil, operation(await, fail))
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
