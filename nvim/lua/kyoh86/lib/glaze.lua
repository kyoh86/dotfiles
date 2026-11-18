local Cache = require("kyoh86.lib.cache")

local file = vim.fs.joinpath(vim.fn.stdpath("cache") --[[ @as string]], "kyoh86-glaze.json")
local cache = Cache.new(file)
local observers = {}
local function changed(key, value, old)
  for callback in pairs(observers[key] or {}) do
    callback(value, old)
  end
end
--- Observe local set/delete/reset operations for one key; returns an unsubscribe function.
---@param key string
---@param callback fun(value:any, old:any)
---@return fun()
local function watch(key, callback)
  observers[key] = observers[key] or {}
  observers[key][callback] = true
  return function()
    observers[key][callback] = nil
  end
end

--- 既に保存済みかチェックする。
---
---@param key string
---@return boolean
local function has(key)
  return cache:has(key)
end

--- 値を保存する。
---
---@param key string
---@param value any
local function set(key, value)
  local old = cache:tryget(key)
  cache:set(key, value)
  changed(key, value, old)
end

--- 値を取得する。値が登録されていない場合は登録されたタイミングでcallbackが呼ばれる。
--- 壊れていれば callback 内で fail() すると値を消すことができる。
---
---@param key string
---@param callback fun(value:any, fail:fun())
local function get_async(key, callback)
  cache:get(key, callback)
end

--- 即時取得するが、キャッシュが無ければ nil を返す。
---
---@param key string
---@return any
local function tryget(key)
  return cache:tryget(key)
end

--- 無ければ compute() で作って保存し、その値を返す。
---
---@param key string
---@param compute fun():any
---@return any
local function ensure(key, compute)
  local value = cache:tryget(key)
  if value ~= nil then
    return value
  end
  value = compute()
  if value ~= nil then
    set(key, value)
  end
  return value
end

--- 指定キーの情報を削除する
---
---@param key string
local function del(key)
  local old = cache:tryget(key)
  cache:del(key)
  changed(key, nil, old)
end

--- 全件をイテレートする
--- 例:
--- for key, value in glaze.each() do
---   vim.print(key, value)
--- end
local function each()
  return cache:each()
end

--- すべての情報を消去する
local function reset()
  local previous = {}
  for key in pairs(observers) do
    previous[key] = cache:tryget(key)
  end
  cache:clear()
  for key in pairs(observers) do
    changed(key, nil, previous[key])
  end
end

return {
  watch = watch,
  get_async = get_async,
  ensure = ensure,

  has = has,
  set = set,
  tryget = tryget,
  del = del,
  each = each,
  reset = reset,
}
