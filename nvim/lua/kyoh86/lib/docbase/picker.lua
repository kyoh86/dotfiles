local P = require("kyoh86.lib.pick")
local client = require("kyoh86.lib.docbase")
local M = {}
local function open_uri(item)
  vim.cmd.edit(vim.fn.fnameescape(item.path))
end

local function service_picker(name, resource, decode, opts)
  P.start(name, function(update)
    client.request({}, resource, nil, function(err, items)
      if err then
        vim.notify(err, vim.log.levels.ERROR)
        update({})
      else
        update(decode(items))
      end
    end)
  end, opts)
end

local function docbase(template)
  service_picker("DocBase " .. (template and "templates" or "posts"), template and "templates" or "posts", function(posts)
    local domain = client.config().domain
    return vim.tbl_map(function(post)
      local params = "domain=" .. domain .. "&" .. (template and "template=" or "postId=") .. post.id
      return {
        text = (post.updated_at or post.created_at or "") .. " " .. post.title,
        path = "docbase://" .. (template and "new-post;" or "post;") .. params,
        url = post.url or ("https://" .. domain .. ".docbase.io/posts/" .. post.id),
        body = post.body,
      }
    end, posts)
  end, {
    choose = open_uri,
    preview = function(buf, item)
      P.preview(buf, item.body or "", "markdown")
    end,
    actions = { { name = "browse", key = "<C-b>", run = P.each(P.browse) } },
  })
end

function M.setup()
  P.register("docbase_posts", "<leader>fdp", "DocBase Posts", function()
    docbase(false)
  end)
  P.register("docbase_templates", "<leader>fdt", "DocBase Templates", function()
    docbase(true)
  end)
end
return M
