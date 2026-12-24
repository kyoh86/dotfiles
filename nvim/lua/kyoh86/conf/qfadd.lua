vim.o.chistory = 100

local function get_focused_qfitem(line1, line2)
  local is_location_list = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].loclist == 1
  local items = is_location_list and vim.fn.getloclist(0) or vim.fn.getqflist()
  return vim.list_slice(items, line1, line2)
end

local function get_focused_lineitem(line1, line2)
  local filename = vim.fn.expand("%:p")
  local list = {}
  for lnum = line1, line2 do
    local text = vim.fn.getline(lnum)
    if vim.fn.trim(text) ~= "" then
      table.insert(list, { filename = filename, lnum = lnum, text = text })
    end
  end
  return list
end

-- Get the focused location items
local function get_focused_location(line1, line2)
  if vim.bo.buftype == "quickfix" then
    return get_focused_qfitem(line1, line2)
  elseif vim.bo.buftype == "" then
    return get_focused_lineitem(line1, line2)
  end
end

vim.api.nvim_create_user_command("QfAdd", function(opts)
  local list = get_focused_location(opts["line1"], opts["line2"])
  local hidden = false
  local action = "a"
  ---@type string|integer|nil
  local nr = "$"
  for _, arg in pairs(opts.fargs) do
    if arg == "-hidden" or arg == "-h" then
      hidden = true
    elseif arg == "-reset" or arg == "-r" then
      if action ~= " " then
        action = "r"
      end
    elseif arg == "-new" or arg == "-n" then
      action = " "
      nr = nil
    elseif string.match(arg, "^-?%d+$") then
      local num = tonumber(arg) --[[@as integer]]
      if num > 0 then
        action = "a"
        nr = num
      end
    end
  end
  vim.fn.setqflist({}, action, {
    nr = nr --[[@as integer]],
    items = list,
  })
  if not hidden then
    vim.cmd.copen()
  end
end, { force = true, range = true, nargs = "*" })
vim.keymap.set({ "!a" }, "Qfadd", "<cmd>QfAdd<cr>", { remap = false, desc = "Quickfixにカーソル位置を追加する" })
vim.keymap.set("n", "<leader>qa", "<cmd>QfAdd<cr>", { desc = "Quickfixにカーソル位置を追加する" })
vim.keymap.set("x", "<leader>qa", ":QfAdd<cr>", { desc = "Quickfixに選択範囲を追加する" })
