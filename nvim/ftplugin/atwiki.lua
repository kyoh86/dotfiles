if vim.b.did_ftplugin then
  return
end
vim.b.did_ftplugin = true

vim.opt_local.wrap = true
vim.opt_local.breakindent = true
vim.opt_local.breakindentopt = "shift:2"
vim.opt_local.conceallevel = 2
vim.opt_local.concealcursor = ""
vim.opt_local.foldlevel = 99
vim.opt_local.foldmethod = "syntax"
vim.opt_local.foldtext = ""

-- 標準の matchit と vim-matchup のどちらでも % で入れ子をたどれる。
vim.b.match_words = [[^#region\>:^#endregion\>]]
vim.b.match_ignorecase = 0

local ns = vim.api.nvim_create_namespace("atwiki")

-- 構文の conceal では長い URL が折り返し幅に含まれるので extmark を使う。
local function conceal(lnum, first, after)
  vim.api.nvim_buf_set_extmark(0, ns, lnum - 1, first - 1, { end_col = after - 1, conceal = "" })
end

local function syntax_at(lnum, col)
  return vim.fn.synIDattr(vim.fn.synID(lnum, col, true), "name")
end

local function decorate()
  vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)
  local separated = true
  for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    local group
    if line:find("^%*") or line:find("^#region") then
      group = syntax_at(i, 1)
    end
    -- 見出しが続くときや原稿に空行があるときは、余白を重ねない。
    local heading = group == "atwikiHeading" or group == "atwikiRegionTitle"
    if heading and not separated then
      vim.api.nvim_buf_set_extmark(0, ns, i - 1, 0, {
        virt_lines = { { { "", "Normal" } } },
        virt_lines_above = true,
      })
    end
    separated = heading or line == ""

    -- #region(題名,open)&bold(){題名} の重複分だけを隠す。
    if group == "atwikiRegionTitle" then
      local _, duplicate = line:match("^#region%(([^,)]+)[^)]*%)()&bold%(%){%1}$")
      if duplicate then
        conceal(i, duplicate, #line + 1)
      end
    end
    -- [[表示名>>URL]] の表示名を残す。コメントや整形済みテキストには触れない。
    for first, target, after in line:gmatch("()%[%[[^%[%]>]+()[^%[%]]*%]%]()") do
      if syntax_at(i, first + 2) == "atwikiLink" then
        conceal(i, first, first + 2)
        conceal(i, target, after)
      end
    end
  end
end

vim.api.nvim_create_autocmd({ "Syntax", "BufWinEnter", "TextChanged", "InsertLeave" }, {
  group = vim.api.nvim_create_augroup("atwiki", { clear = false }),
  buffer = 0,
  callback = decorate,
})

vim.b.undo_ftplugin = table.concat({
  "setlocal wrap< breakindent< breakindentopt< conceallevel< concealcursor< foldmethod< foldlevel< foldtext<",
  "unlet! b:match_words b:match_ignorecase",
  ("call nvim_buf_clear_namespace(0, %d, 0, -1)"):format(ns),
  "autocmd! atwiki * <buffer>",
}, " | ")
