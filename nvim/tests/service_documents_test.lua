-- Real URI autocmds/picker actions, controllable asynchronous API responses.
vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local queue, messages = {}, {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
local function request(service, route, resource, payload, callback)
  local operation = { route = vim.deepcopy(route), resource = resource, payload = payload, callback = callback }
  operation.route.service = service
  queue[#queue + 1] = operation
  return function()
    operation.cancelled = true
  end
end
for _, service in ipairs({ "docbase", "inkdrop" }) do
  local client = require("kyoh86.lib." .. service)
  client.request = function(...)
    return request(service, ...)
  end
end
local function reply(err, result)
  local operation = table.remove(queue, 1)
  assert(operation)
  if not operation.cancelled then
    operation.callback(err, result)
  end
  return operation
end
local function equal(expected, actual)
  assert(vim.deep_equal(expected, actual), vim.inspect({ expected, actual }))
end
local function check()
  vim.cmd.runtime("lua/kyoh86/conf/docbase.lua")
  vim.cmd.runtime("lua/kyoh86/conf/inkdrop.lua")
  local fields = { title = "Title", body = "Body", scope = "private", draft = true, tags = {}, groups = {} }
  vim.cmd.edit("docbase://new-post;domain=wacul&template=17")
  local buf = vim.api.nvim_get_current_buf()
  assert(vim.bo[buf].readonly and not vim.bo[buf].modifiable)
  reply(nil, { fields = vim.deepcopy(fields) })
  assert(vim.bo[buf].modifiable and not vim.bo[buf].modified)
  vim.api.nvim_buf_set_lines(buf, -2, -1, false, { "Edited" })
  vim.cmd.write()
  assert(vim.bo[buf].modified)
  assert(not pcall(vim.cmd.write)) -- no concurrent saves
  reply("HTTP 401")
  assert(vim.bo[buf].modified)
  vim.cmd.write()
  local submitted = queue[1].payload.fields
  reply(nil, { id = "42", fields = submitted })
  assert(not vim.bo[buf].modified)
  equal("docbase://post;domain=wacul&postId=42", vim.api.nvim_buf_get_name(buf))
  -- :wq refuses to close while an asynchronous save is pending.
  vim.api.nvim_buf_set_lines(buf, -2, -1, false, { "Again" })
  vim.cmd.wq()
  assert(vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified)
  local saved = queue[1].payload.fields
  vim.api.nvim_buf_set_lines(buf, -2, -1, false, { "New edit during save" })
  reply(nil, { id = "42", fields = saved })
  assert(vim.bo[buf].modified)
  equal("New edit during save", vim.api.nvim_buf_get_lines(buf, -2, -1, false)[1])
  vim.cmd.write()
  saved = queue[1].payload.fields
  reply(nil, { id = "42", fields = saved })
  assert(not vim.bo[buf].modified)
  -- Forced deletion explicitly discards; a late response cannot touch another buffer.
  vim.api.nvim_buf_set_lines(buf, -2, -1, false, { "Discard" })
  vim.cmd.write()
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(queue[1].cancelled)
  reply(nil, { id = "42", fields = saved })
  -- Picker callbacks open the same URIs and metadata keeps unsaved content.
  local P = require("kyoh86.lib.pick")
  P.register = function(name, _, _, callback)
    P[name] = callback
  end
  local selected, actions
  P.start = function(_, items, opts)
    local values = items
    if type(items) == "function" then
      items(function(result)
        values = result
      end)
    end
    selected = function()
      opts.choose(values[1])
    end
    actions = opts.actions
  end
  require("kyoh86.lib.pick.services").setup()
  P.inkdrop_note()
  reply(nil, { { _id = "note:test", title = "Note" } })
  selected()
  buf = vim.api.nvim_get_current_buf()
  local metadata = { bookId = "book:old", tags = {}, status = "none" }
  reply(nil, { fields = { title = "Note", body = "Old" }, metadata = metadata })
  vim.api.nvim_buf_set_lines(buf, 2, -1, false, { "Unsaved" })
  P.inkdrop_book()
  reply(nil, { { _id = "book:new", name = "New" } })
  actions[1].run({ { id = "book:new" } })
  metadata.bookId = "book:new"
  reply(nil, { metadata = metadata })
  equal("book:new", vim.b[buf].inkdrop_note_book_id)
  assert(vim.bo[buf].modified)
  P.inkdrop_tag()
  reply(nil, { { _id = "tag:new", name = "New" } })
  actions[1].run({ { id = "tag:new" } })
  metadata.tags = { "tag:new" }
  reply(nil, { metadata = metadata })
  equal({ "tag:new" }, vim.b[buf].inkdrop_note_tag_ids)
  actions[2].run({ { id = "tag:new" } })
  metadata.tags = {}
  reply(nil, { metadata = metadata })
  P.inkdrop_status()
  actions[1].run({ { filter = { status = "active" } } })
  metadata.status = "active"
  reply(nil, { metadata = metadata })
  equal("active", vim.b[buf].inkdrop_note_status)
  equal({}, vim.b[buf].inkdrop_note_tag_ids)
  -- Failed saves keep local contents. A forced reload explicitly discards.
  vim.cmd.write()
  reply("HTTP request failed or timed out")
  equal("Unsaved", vim.api.nvim_buf_get_lines(buf, 2, -1, false)[1])
  assert(vim.bo[buf].modified)
  vim.cmd.write()
  vim.cmd("edit!")
  assert(queue[1].cancelled)
  reply(nil, { fields = { title = "Late", body = "Late" }, metadata = metadata })
  reply(nil, { fields = { title = "Reloaded", body = "Reloaded" }, metadata = metadata })
  equal("# Reloaded", vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
  print("service_documents_test: ok")
end
local ok, err = xpcall(check, debug.traceback)
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd.cquit()
end
vim.cmd("qa!")
