local M = {}
local function fields(note)
  return { title = note.title or "", body = note.body or "" }
end
local function document(note)
  return { fields = fields(note), metadata = { bookId = note.bookId, tags = note.tags or {}, status = note.status or "none" } }
end
function M.run(request, route, resource, payload, fail)
  if vim.list_contains({ "notes", "books", "tags" }, resource) then
    local items = {}
    repeat
      local batch = request("GET", resource .. "?limit=100&skip=" .. #items .. (resource == "notes" and "&sort=updatedAt&descending=true" or ""))
      vim.list_extend(items, batch)
      if #batch < 100 then
        return items
      end
    until false
  end
  if not route.id or not route.id:match("^note:[%w_-]+$") then
    fail("Invalid Inkdrop note ID")
  end
  local note = request("GET", route.id)
  if note._id ~= route.id or not note._rev then
    fail("Inkdrop note is missing or read-only")
  end
  if resource == "read" then
    return document(note)
  end
  local changed = { _rev = note._rev }
  if resource == "write" then
    if not vim.deep_equal(fields(note), payload.original) then
      fail("Inkdrop note changed remotely; keep your edits before reloading")
    end
    changed.title, changed.body = payload.fields.title, payload.fields.body
  elseif resource == "metadata" then
    local action, value = payload.action, payload.value
    if action == "book" and value:match("^book:[%w_-]+$") then
      changed.bookId = value
    elseif action == "status" and vim.list_contains({ "none", "active", "onHold", "completed", "dropped" }, value) then
      changed.status = value
    elseif (action == "add_tag" or action == "remove_tag") and value:match("^tag:[%w_-]+$") then
      changed.tags = vim.tbl_filter(function(tag)
        return tag ~= value
      end, note.tags or {})
      if action == "add_tag" then
        table.insert(changed.tags, value)
      end
    else
      fail("Invalid Inkdrop metadata change")
    end
  else
    fail("Unknown Inkdrop operation")
  end
  -- Partial update keeps untouched fields on the server, including large integers.
  local saved = request("POST", route.id, changed)
  if not saved.ok or saved.id ~= route.id then
    fail("Inkdrop did not confirm the write")
  end
  for k, value in pairs(changed) do
    note[k] = value
  end
  return document(note)
end
return M
