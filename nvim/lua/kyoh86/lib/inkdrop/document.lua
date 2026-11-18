local M = {}
local engine
local function route_for(uri)
  local id = uri:match("^inkdrop://note;noteId=(note:[%w_-]+)$")
  if not id then
    error("Invalid Inkdrop URI", 0)
  end
  return { id = id }
end
local function render(_, fields)
  local lines = fields.title ~= "" and { "# " .. fields.title, "" } or {}
  return vim.list_extend(lines, vim.split(fields.body, "\n", { plain = true }))
end
local function parse_inkdrop(lines)
  local title = lines[1]:match("^# (.*)$")
  local start = title and (lines[2] == "" and 3 or 2) or 1
  return { title = title or "", body = table.concat(lines, "\n", start) }
end

local function update(buf, route, result)
  local metadata = result.metadata
  if not metadata then
    return
  end
  vim.bo[buf].filetype = "inkdrop_note.markdown"
  vim.b[buf].inkdrop_note_id = route.id
  vim.b[buf].inkdrop_note_book_id = metadata.bookId
  vim.b[buf].inkdrop_note_tag_ids = metadata.tags
  vim.b[buf].inkdrop_note_status = metadata.status
end

function M.metadata(buf, action, value)
  if not engine then
    vim.notify("Open an Inkdrop note first", vim.log.levels.WARN)
    return
  end
  engine.change(buf, "metadata", { action = action, value = value })
end
function M.setup()
  engine = require("kyoh86.lib.remote_document").new({
    name = "inkdrop",
    pattern = "inkdrop://*",
    route = route_for,
    render = render,
    parse = parse_inkdrop,
    request = function(...)
      return require("kyoh86.lib.inkdrop").request(...)
    end,
    update = update,
  })
  engine.setup()
end
return M
