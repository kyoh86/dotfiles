local P = require("kyoh86.lib.pick")
local client = require("kyoh86.lib.inkdrop")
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

function M.notes(filter)
  filter = filter or {}
  service_picker("Inkdrop notes", "notes", function(notes)
    local entries = {}
    for _, note in ipairs(notes) do
      if (not filter.book or filter.book == note.bookId) and (not filter.tag or vim.list_contains(note.tags or {}, filter.tag)) and (not filter.status or filter.status == (note.status or "none")) and (not filter.pinned or note.pinned) then
        entries[#entries + 1] = {
          text = note.title or "(untitled)",
          path = "inkdrop://note;noteId=" .. note._id,
          body = note.body,
        }
      end
    end
    return entries
  end, {
    choose = open_uri,
    preview = function(buf, item)
      P.preview(buf, item.body or "", "markdown")
    end,
  })
end

local function inkdrop_metadata(kind)
  local buf = vim.api.nvim_get_current_buf()
  local actions = { {
    name = kind == "books" and "現在のノートを移動" or "現在のノートにタグ追加",
    key = "<C-g>",
    run = function(items)
      require("kyoh86.lib.inkdrop.document").metadata(buf, kind == "books" and "book" or "add_tag", items[1].id)
    end,
  } }
  if kind == "tags" then
    actions[#actions + 1] = {
      name = "現在のノートからタグ削除",
      key = "<C-d>",
      run = function(items)
        require("kyoh86.lib.inkdrop.document").metadata(buf, "remove_tag", items[1].id)
      end,
    }
  end
  service_picker("Inkdrop " .. kind, kind, function(items)
    return vim.tbl_map(function(entry)
      return { text = entry.name, id = entry._id }
    end, items)
  end, {
    choose = function(item)
      M.notes({ [kind == "books" and "book" or "tag"] = item.id })
    end,
    actions = actions,
  })
end

local function statuses()
  local buf = vim.api.nvim_get_current_buf()
  local items = {
    { text = "All notes", filter = {} },
    { text = "Pinned notes", filter = { pinned = true } },
  }
  for _, status in ipairs({ "none", "active", "onHold", "completed", "dropped" }) do
    items[#items + 1] = { text = status, filter = { status = status } }
  end
  P.start("Inkdrop status", items, {
    choose = function(item)
      M.notes(item.filter)
    end,
    actions = { {
      name = "現在のノートのstatus変更",
      key = "<C-g>",
      run = function(selected)
        if selected[1].filter.status then
          require("kyoh86.lib.inkdrop.document").metadata(buf, "status", selected[1].filter.status)
        end
      end,
    } },
  })
end

function M.setup()
  P.register("inkdrop_note", "<leader>fin", "Inkdrop Notes", M.notes)
  P.register("inkdrop_book", "<leader>fib", "Inkdrop Books", function()
    inkdrop_metadata("books")
  end)
  P.register("inkdrop_tag", "<leader>fit", "Inkdrop Tags", function()
    inkdrop_metadata("tags")
  end)
  P.register("inkdrop_status", "<leader>fis", "Inkdrop Status", statuses)
end
return M
