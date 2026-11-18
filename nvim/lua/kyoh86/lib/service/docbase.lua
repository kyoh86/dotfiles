local M = {}
local keys = { "title", "body", "scope", "draft", "tags", "groups" }
local function fields(post)
  return { title = post.title or "", body = post.body or "", scope = post.scope or "private", draft = post.draft == true, tags = vim.tbl_map(function(tag)
    return tag.name
  end, post.tags or {}), groups = vim.tbl_map(function(group)
    return group.name
  end, post.groups or {}) }
end
local function expand(request, value)
  local profile
  return (
    value:gsub("%%{([%a_]+)([^}]*)}", function(key, offset)
      local profile_key = ({ name = "name", me = "name", id = "id", avatar = "profile_image_url", icon = "profile_image_url" })[key]
      if profile_key and offset == "" then
        profile = profile or request("GET", "profile")
        return profile[profile_key] and tostring(profile[profile_key]) or "%{" .. key .. "}"
      end
      local time = os.date("*t")
      if offset ~= "" then
        local amount, unit = offset:match("^:([+-]%d+)([ymdw])$")
        if not amount then
          return "%{" .. key .. offset .. "}"
        end
        amount = tonumber(amount)
        if unit == "y" then
          time.year = time.year + amount
        elseif unit == "m" then
          time.month = time.month + amount
        else
          time.day = time.day + amount * (unit == "w" and 7 or 1)
        end
        time = os.date("*t", os.time(time))
      end
      local stamp = os.time(time)
      local values = { year = time.year % 100, Year = time.year, month = time.month, Month = time.month, monthname = os.date("%B", stamp), Monthname = os.date("%B", stamp), day = time.day, week = time.wday - 1, Week = time.wday - 1, weekday = time.wday - 1, Weekday = time.wday - 1, week_en = os.date("%a", stamp), hour = time.hour, hours = time.hour, minute = time.min, minutes = time.min, second = time.sec, seconds = time.sec, emoji = "👍" }
      local beginning = vim.deepcopy(time)
      beginning.day = beginning.day - beginning.wday + 1
      values.beginning_of_week = os.date("%a %b %d %Y", os.time(beginning))
      return values[key] ~= nil and tostring(values[key]) or "%{" .. key .. offset .. "}"
    end)
  )
end
function M.run(request, route, resource, payload, fail)
  if resource == "posts" or resource == "templates" then
    local posts, page = {}, 1
    repeat
      local query = resource == "templates" and "tag%3Atemplate" or "desc%3Achanged_at"
      local response = request("GET", "posts?q=" .. query .. "&per_page=100&page=" .. page)
      vim.list_extend(posts, response.posts)
      if #response.posts == 0 or not response.meta or not response.meta.next_page or response.meta.next_page == vim.NIL or response.meta.next_page == "" then
        return posts
      end
      page = page + 1
    until false
  end
  for _, id in pairs({ route.id, route.template }) do
    if not tostring(id):match("^%d+$") then
      fail("Invalid DocBase post ID")
    end
  end
  if resource == "read" then
    local value = { title = "", body = "", scope = "private", draft = true, tags = {}, groups = {} }
    if route.id or route.template then
      value = fields(request("GET", "posts/" .. (route.id or route.template)))
    end
    if route.template then
      value.tags = vim.tbl_filter(function(tag)
        return tag ~= "template"
      end, value.tags)
      value.title, value.body = expand(request, value.title), expand(request, value.body)
    end
    return { fields = value }
  end
  if resource ~= "write" then
    fail("Unknown DocBase operation")
  end
  local value, changed = payload.fields, {}
  if route.id then
    local current = fields(request("GET", "posts/" .. route.id))
    if not vim.deep_equal(current, payload.original) then
      fail("DocBase post changed remotely; keep your edits before reloading")
    end
    for _, key in ipairs(keys) do
      if not vim.deep_equal(current[key], value[key]) then
        changed[key] = value[key]
      end
    end
    if not next(changed) then
      return { id = route.id, fields = current }
    end
  else
    changed = vim.deepcopy(value)
  end
  local groups_changed = changed.groups ~= nil or changed.scope ~= nil
  changed.groups = nil
  if value.scope == "group" and groups_changed then
    local available, page = {}, 1
    repeat
      local groups = request("GET", "groups?per_page=200&page=" .. page)
      for _, group in ipairs(groups) do
        available[group.name] = group.id
      end
      if #groups < 200 then
        break
      end
      page = page + 1
    until false
    changed.groups = {}
    for _, name in ipairs(value.groups) do
      if not available[name] then
        fail("DocBase group scope requires valid group names")
      end
      table.insert(changed.groups, available[name])
    end
    if #changed.groups == 0 then
      fail("DocBase group scope requires valid group names")
    end
    changed.scope = "group"
  end
  changed.notice = false
  local saved = request(route.id and "PATCH" or "POST", route.id and "posts/" .. route.id or "posts", changed)
  if not saved.id then
    fail("DocBase did not return a post ID", not route.id)
  end
  return { id = tostring(saved.id), fields = fields(saved) }
end
return M
