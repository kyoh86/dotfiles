vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local service = require("kyoh86.lib.service.docbase")
local function fail(message)
  error(message, 0)
end
local calls, created = {}, nil
local function request(method, path, body)
  calls[#calls + 1] = { method = method, path = path, body = body }
  if path:match("^posts%?") then
    if path:match("page=1$") then
      return { posts = { { id = 1 } }, meta = { next_page = "untrusted URL" } }
    end
    return { posts = { { id = 2 } }, meta = { next_page = vim.NIL } }
  elseif path == "posts/7" then
    return { id = 7, title = "Hello %{me}", body = "%{Year} %{day:+1d}", scope = "group", draft = true, tags = { { name = "template" }, { name = "work" } }, groups = { { name = "Team" } } }
  elseif path == "profile" then
    return { name = "Dummy" }
  elseif path:match("^groups%?") then
    return { { id = 9, name = "Team" } }
  elseif method == "POST" and path == "posts" then
    created = body
    return { id = 8, title = body.title, body = body.body, scope = body.scope, draft = body.draft, tags = { { name = "work" } }, groups = { { name = "Team" } } }
  end
  error("Unexpected endpoint: " .. path)
end
local posts = service.run(request, {}, "posts", nil, fail)
assert(#posts == 2 and calls[2].path:match("page=2$"))
local template = service.run(request, { template = "7" }, "read", nil, fail)
assert(template.fields.title == "Hello Dummy" and template.fields.tags[1] == "work" and #template.fields.tags == 1)
assert(not template.fields.body:find("%%{"))
local saved = service.run(request, {}, "write", { fields = template.fields }, fail)
assert(saved.id == "8" and created.notice == false and created.groups[1] == 9)
local bad = vim.deepcopy(template.fields)
bad.groups = { "Missing" }
assert(not pcall(service.run, request, {}, "write", { fields = bad }, fail))
local blank = service.run(request, {}, "read", nil, fail)
assert(blank.fields.draft and blank.fields.scope == "private")
assert(not pcall(service.run, request, { id = "../escape" }, "read", nil, fail))
print("service_docbase_test: ok")
vim.cmd.quit()
