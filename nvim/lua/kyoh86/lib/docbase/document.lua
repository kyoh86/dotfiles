local M = {}
local function route_for(uri)
  local domain, id = uri:match("^docbase://post;domain=([%w-]+)&postId=(%d+)$")
  if id then
    return { domain = domain, id = id }
  end
  local template
  domain, template = uri:match("^docbase://new%-post;domain=([%w-]+)&template=(%d+)$")
  domain = domain or uri:match("^docbase://new%-post;domain=([%w-]+)$")
  if domain then
    return { domain = domain, template = template }
  end
  error("Invalid DocBase URI", 0)
end
local function render(route, fields)
  local lines = {}
  lines = { "---", "title: " .. vim.json.encode(fields.title), "scope: " .. fields.scope, "draft: " .. tostring(fields.draft) }
  for _, key in ipairs({ "tags", "groups" }) do
    if #fields[key] == 0 then
      lines[#lines + 1] = key .. ": []"
    else
      lines[#lines + 1] = key .. ":"
      for _, name in ipairs(fields[key]) do
        lines[#lines + 1] = "  - " .. vim.json.encode(name)
      end
    end
  end
  lines[#lines + 1] = "---"
  return vim.list_extend(lines, vim.split(fields.body, "\n", { plain = true }))
end

local function parse_string(value)
  if value:sub(1, 1) == '"' then
    local ok, decoded = pcall(vim.json.decode, value)
    if not ok or type(decoded) ~= "string" then
      error("Invalid quoted DocBase front matter value", 0)
    end
    return decoded
  end
  if value:sub(1, 1) == "'" and value:sub(-1) == "'" then
    return (value:sub(2, -2):gsub("''", "'"))
  end
  return value
end

local function parse_docbase(lines)
  if lines[1] ~= "---" then
    error("DocBase post needs front matter delimited by ---", 0)
  end
  local fields = { scope = "private", draft = false, tags = {}, groups = {} }
  local list, seen = nil, {}
  for index = 2, #lines do
    local line = lines[index]
    if line == "---" then
      if not fields.title or vim.trim(fields.title) == "" then
        error("DocBase title is required", 0)
      end
      fields.body = table.concat(lines, "\n", index + 1)
      return fields
    end
    local item = line:match("^%s+%-%s+(.+)$")
    local key, value = line:match("^(%a+):%s*(.-)%s*$")
    if item and list then
      table.insert(fields[list], parse_string(item))
    elseif key and not seen[key] then
      seen[key], list = true, nil
      if key == "title" then
        fields.title = parse_string(value)
      elseif key == "scope" and vim.tbl_contains({ "private", "group", "everyone" }, value) then
        fields.scope = value
      elseif key == "draft" and (value == "true" or value == "false") then
        fields.draft = value == "true"
      elseif (key == "tags" or key == "groups") and value == "" then
        list = key
      elseif key == "tags" or key == "groups" then
        local ok, values = pcall(vim.json.decode, value)
        if not ok or not vim.islist(values) or not vim.iter(values):all(function(name)
          return type(name) == "string"
        end) then
          error("Invalid DocBase front matter list: " .. key, 0)
        end
        fields[key] = values
      else
        error("Invalid DocBase front matter field: " .. key, 0)
      end
    elseif line:match("%S") and not line:match("^%s*#") then
      error("Invalid DocBase front matter on line " .. index, 0)
    end
  end
  error("DocBase front matter is missing its closing ---", 0)
end

local function update(buf, route, result)
  if not route.id and result.id then
    route.id, route.template = result.id, nil
    local name = "docbase://post;domain=" .. route.domain .. "&postId=" .. route.id
    if not pcall(vim.api.nvim_buf_set_name, buf, name) then
      vim.notify("DocBase saved; canonical URI is already open", vim.log.levels.WARN)
    end
  end
  vim.bo[buf].filetype = route.id and "docbase_post.markdown" or "docbase_new_post.markdown"
end
function M.setup()
  require("kyoh86.lib.remote_document")
    .new({
      name = "docbase",
      pattern = "docbase://*",
      route = route_for,
      render = render,
      parse = parse_docbase,
      request = function(...)
        return require("kyoh86.lib.docbase").request(...)
      end,
      update = update,
      uncertain_message = "Creation result is unknown; check DocBase before creating another post",
    })
    .setup()
end
return M
