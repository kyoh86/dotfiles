local M = {}
local documents = {}

local api = require("kyoh86.lib.service.api")

function M.request(route, resource, payload, callback)
  return api.request(route, resource, payload, callback)
end

local function route_for(uri)
  local domain, id = uri:match("^docbase://post;domain=([%w-]+)&postId=(%d+)$")
  if id then
    return { service = "docbase", domain = domain, id = id }
  end
  local template
  domain, template = uri:match("^docbase://new%-post;domain=([%w-]+)&template=(%d+)$")
  domain = domain or uri:match("^docbase://new%-post;domain=([%w-]+)$")
  if domain then
    return { service = "docbase", domain = domain, template = template }
  end
  id = uri:match("^inkdrop://note;noteId=(note:[%w_-]+)$")
  if id then
    return { service = "inkdrop", id = id }
  end
  error("Invalid DocBase or Inkdrop document URI", 0)
end

local function render(route, fields)
  local lines = {}
  if route.service == "docbase" then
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
  elseif fields.title ~= "" then
    lines = { "# " .. fields.title, "" }
  end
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

local function parse_inkdrop(lines)
  local title = lines[1]:match("^# (.*)$")
  local start = title and (lines[2] == "" and 3 or 2) or 1
  return { title = title or "", body = table.concat(lines, "\n", start) }
end

local function set_metadata(buf, route, metadata)
  vim.b[buf].inkdrop_note_id = route.id
  vim.b[buf].inkdrop_note_book_id = metadata.bookId
  vim.b[buf].inkdrop_note_tag_ids = metadata.tags
  vim.b[buf].inkdrop_note_status = metadata.status
end

local function read(buf, name)
  local old = documents[buf]
  if old and old.saving then
    error("Wait for the service save before reloading", 0)
  end
  if old and old.cancel then
    old.cancel()
  end
  local route = route_for(name)
  local document = { route = route }
  documents[buf] = document
  local options = vim.bo[buf]
  options.buftype, options.swapfile, options.bufhidden = "acwrite", false, "hide"
  options.modifiable, options.readonly = false, true
  document.cancel = M.request(route, "read", nil, function(err, result)
    if documents[buf] ~= document or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    document.cancel = nil
    if err then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    options.modifiable, options.readonly = true, false
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, render(route, result.fields))
    options.modified = false
    document.original = result.fields
    if route.service == "inkdrop" then
      set_metadata(buf, route, result.metadata)
      options.filetype = "inkdrop_note.markdown"
    else
      options.filetype = route.id and "docbase_post.markdown" or "docbase_new_post.markdown"
    end
  end)
end

local function write(buf)
  local document = documents[buf]
  if not document or not document.original then
    error("Wait for the document to load before saving", 0)
  end
  if document.saving then
    error("A service save is already in progress", 0)
  end
  if document.uncertain then
    error("Creation result is unknown; check DocBase before creating another post", 0)
  end
  local route = document.route
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local fields = route.service == "docbase" and parse_docbase(lines) or parse_inkdrop(lines)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  document.saving = true
  -- Keep modified until the exact submitted contents have been acknowledged.
  vim.bo[buf].modified = true
  document.cancel = M.request(route, "write", { fields = fields, original = document.original }, function(err, result)
    if documents[buf] ~= document or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    document.cancel, document.saving = nil, false
    if err then
      -- A lost create response may already have created a post. Never silently duplicate it.
      if result and result.uncertain then
        document.uncertain = true
      end
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    document.original = result.fields
    if result.metadata then
      set_metadata(buf, route, result.metadata)
    end
    if route.service == "docbase" and not route.id then
      route.id, route.template = result.id, nil
      local name = "docbase://post;domain=" .. route.domain .. "&postId=" .. route.id
      if not pcall(vim.api.nvim_buf_set_name, buf, name) then
        vim.notify("DocBase saved; canonical URI is already open", vim.log.levels.WARN)
      end
      vim.bo[buf].filetype = "docbase_post.markdown"
    end
    if vim.api.nvim_buf_get_changedtick(buf) == tick then
      if not vim.deep_equal(fields, result.fields) then
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, render(route, result.fields))
      end
      vim.bo[buf].modified = false
    end
    vim.notify("Service document saved")
  end)
end

function M.inkdrop_metadata(buf, action, value)
  local document = documents[buf]
  if not document or not document.original or document.route.service ~= "inkdrop" then
    vim.notify("Inkdrop ノートを開いてから実行してください", vim.log.levels.WARN)
    return
  end
  if document.saving then
    vim.notify("A service save is already in progress", vim.log.levels.WARN)
    return
  end
  document.saving = true
  document.cancel = M.request(document.route, "metadata", { action = action, value = value }, function(err, result)
    if documents[buf] ~= document or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    document.cancel, document.saving = nil, false
    if err then
      vim.notify(err, vim.log.levels.ERROR)
    else
      set_metadata(buf, document.route, result.metadata)
    end
  end)
end

local function setup_login()
  require("kyoh86.lib.service.auth").setup()
  for command, service in pairs({ DocbaseLogin = "docbase", InkdropLogin = "inkdrop" }) do
    vim.api.nvim_create_user_command(command, function()
      local config = require("kyoh86.lib.service.config").get()
      M.request({ service = service, domain = config.docbase.domain }, service == "docbase" and "posts" or "notes", nil, function(err)
        vim.notify(err or "1Password authentication succeeded", err and vim.log.levels.ERROR or vim.log.levels.INFO)
      end)
    end, { desc = "Verify configured 1Password service credentials without storing them" })
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("kyoh86.service_documents", { clear = true })
  local patterns = { "docbase://*", "inkdrop://*" }
  vim.api.nvim_create_autocmd("BufReadCmd", {
    group = group,
    pattern = patterns,
    callback = function(event)
      read(event.buf, event.match)
    end,
  })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    pattern = patterns,
    callback = function(event)
      write(event.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
    group = group,
    callback = function(event)
      local document = documents[event.buf]
      documents[event.buf] = nil
      if document and document.cancel then
        document.cancel()
      end
    end,
  })
  vim.api.nvim_create_autocmd("QuitPre", {
    group = group,
    callback = function()
      for buf, document in pairs(documents) do
        if document.saving and vim.api.nvim_buf_is_valid(buf) then
          error("Wait for the service save before quitting; use :bdelete! to explicitly discard the buffer", 0)
        end
      end
    end,
  })
  setup_login()
end

return M
