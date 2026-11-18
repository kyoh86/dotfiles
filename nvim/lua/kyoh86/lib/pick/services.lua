local P = require("kyoh86.lib.pick")
local M = {}
local function zenn()
  local cwd = vim.fn.getcwd()
  local items = {}
  for _, path in ipairs(vim.fn.globpath(cwd .. "/articles", "*.md", false, true)) do
    local meta = {}
    for _, line in ipairs(vim.fn.readfile(path, "", 50)) do
      local key, value = line:match("^([%w_]+):%s*(.*)$")
      if key then
        if value:sub(1, 1) == '"' then
          local ok, decoded = pcall(vim.json.decode, value)
          value = ok and decoded or value
        elseif value:sub(1, 1) == "'" then
          value = value:sub(2, -2):gsub("''", "'")
        end
        meta[key] = value
      end
    end
    local slug = vim.fn.fnamemodify(path, ":t:r")
    local stat = vim.uv.fs_stat(path)
    items[#items + 1] = {
      text = os.date("%Y-%m-%d", stat.mtime.sec) .. " " .. (meta.emoji or "") .. " " .. (meta.title or slug) .. " " .. slug,
      path = path,
      url = "http://localhost:8000/articles/" .. slug,
    }
  end
  table.sort(items, function(a, b)
    return a.text > b.text
  end)
  P.start("Zenn articles", items, { actions = { { name = "ローカルプレビュー", key = "<C-b>", run = P.each(P.browse) } } })
end

function M.setup()
  require("kyoh86.lib.docbase.picker").setup()
  require("kyoh86.lib.inkdrop.picker").setup()
  P.register("zenn-dev-article", "<leader>fza", "Zenn.dev記事", zenn)
end
return M
