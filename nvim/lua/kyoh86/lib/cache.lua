local ffi = require("ffi")
ffi.cdef("int flock(int fd, int operation);")
local LOCK_EX = 2 -- flock(2), Linux and macOS

local Cache = {}
Cache.__index = Cache

--- Create a new Cache instance backed by a specified file.
--- This will load any previously stored data from the file.
--- @param file string The filepath where the cache will be persisted.
function Cache.new(file)
  local self = setmetatable({
    store = {},
    waiters = {},
    filepath = file,
  }, Cache)
  self.store = self:read()
  return self
end

function Cache:set(key, value)
  self:persist(key, value)
  if self.waiters[key] then
    local waiters = self.waiters[key]
    self.waiters[key] = nil
    for _, waiter in ipairs(waiters) do
      waiter(value, function()
        self:del(key)
      end)
    end
  end
end

--- Retrieve a cached value. If the value is not yet available, the callback
--- will be queued and invoked once the value is set. If the returned value is invalid,
--- the callback can invoke `fail()` to remove the entry from the cache.
---
--- @param key string The key associated with the cached value.
--- @param callback fun(value: string, fail: fun()) Called when the value is available. `value` is the cached data, and `fail()` removes the key from the cache if invalid.
function Cache:get(key, callback)
  if self.store[key] ~= nil then
    callback(self.store[key], function()
      self:del(key)
    end)
    return
  end

  if not self.waiters[key] then
    self.waiters[key] = {}
  end
  table.insert(self.waiters[key], callback)
end

--- Try to get a value. If the value is not yet available, return nil.
--- @param key string The key to get.
--- @return any A value if it is stored, nil otherwise.
function Cache:tryget(key)
  return self.store[key]
end

--- Ensure a value exists for the key. If missing, compute and store it.
--- @param key string The key to ensure.
--- @param compute fun(): any Function to compute the value.
--- @return any The stored or computed value.
function Cache:ensure(key, compute)
  if self.store[key] ~= nil then
    return self.store[key]
  end
  local value = compute()
  if value ~= nil then
    self:set(key, value)
  end
  return value
end

--- Check whether a value is stored under the given key.
--- @param key string The key to check.
--- @return boolean True if a value is stored, false otherwise.
function Cache:has(key)
  return self.store[key] ~= nil
end

--- Remove the value associated with the specified key.
--- After removal, the updated store is persisted to the file.
function Cache:del(key)
  self:persist(key, nil)
  self.waiters[key] = nil
end

--- Iterate over all stored values in the cache.
function Cache:each()
  return pairs(self.store)
end

--- Clear all stored values, making the cache empty.
--- The change is then persisted to the file.
function Cache:clear()
  self:persist(nil, nil)
  self.waiters = {}
end

function Cache:read()
  local fd, err, code = vim.uv.fs_open(self.filepath, "r", 0)
  if not fd then
    if code == "ENOENT" then
      return {}
    end
    error(err, 0)
  end
  local ok, contents = pcall(function()
    local stat = assert(vim.uv.fs_fstat(fd))
    return assert(vim.uv.fs_read(fd, stat.size, 0))
  end)
  assert(vim.uv.fs_close(fd))
  assert(ok, contents)
  local valid, values = pcall(vim.json.decode, contents)
  if valid and type(values) == "table" and not vim.islist(values) then
    return values
  end
  return {}
end

-- Keep a stable lock inode across renames. Closing the fd (including on process
-- exit) releases the kernel lock without leaving other editors locked out.
function Cache:persist(key, value)
  vim.fn.mkdir(vim.fs.dirname(self.filepath), "p")
  local lock = assert(vim.uv.fs_open(self.filepath .. ".lock", "a", 384))
  local fd, tmp
  local ok, err = pcall(function()
    while ffi.C.flock(lock, LOCK_EX) ~= 0 do
      local errno = ffi.errno()
      if errno ~= 4 then -- EINTR
        error("Cannot lock " .. self.filepath .. " (errno " .. errno .. ")")
      end
    end
    local store = vim.empty_dict()
    if key then
      store = self:read()
      store[key] = value
    end
    local bytes = vim.json.encode(store)
    local temporary, name = vim.uv.fs_mkstemp(self.filepath .. ".XXXXXX")
    assert(temporary, name)
    fd, tmp = temporary, name
    assert(vim.uv.fs_write(fd, bytes, 0) == #bytes, "Incomplete cache write")
    assert(vim.uv.fs_close(fd))
    fd = nil
    assert(vim.uv.fs_rename(tmp, self.filepath))
    tmp = nil
    self.store = store
  end)
  if fd then
    vim.uv.fs_close(fd)
  end
  if tmp then
    vim.uv.fs_unlink(tmp)
  end
  assert(vim.uv.fs_close(lock))
  assert(ok, err)
end

return Cache
