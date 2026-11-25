local M = {}
local active

-- Keep the reported paths relative to the directory supplied by Git. Comparing
-- complete components also keeps sibling repositories such as app-old out.
local function files_under(dir)
  local prefix = dir:gsub("/+$", "") .. "/"
  local files = {}
  for _, buf in ipairs(vim.fn.getbufinfo({ bufmodified = 1 })) do
    if vim.bo[buf.bufnr].buftype == "" and vim.startswith(buf.name, prefix) then
      table.insert(files, buf.name:sub(#prefix + 1))
    end
  end
  return files
end

function M.status(dir, limit)
  local files = files_under(dir)
  local total = #files
  if limit then
    local count = math.modf(limit)
    if count < 0 then
      count = total + count
    end
    for index = total, math.max(count, 0) + 1, -1 do
      files[index] = nil
    end
  end
  return { files = files, total = total, truncated = #files < total }
end

function M.cancel(id)
  if active and active.id == id then
    local win = active.win
    active = nil
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
end

function M.confirm(dir, channel, id, timeout_ms)
  local files = files_under(dir)
  if #files == 0 then
    return "ok"
  end
  if active or #vim.api.nvim_list_uis() == 0 then
    return "skip"
  end

  local lines = { "Unsaved files in " .. vim.fn.strtrans(dir), "", "Commit anyway? [y/N]", "" }
  for _, file in ipairs(files) do
    table.insert(lines, vim.fn.strtrans(file))
  end
  local width = 1
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  width = math.min(width, vim.o.columns - 2)
  local height = math.min(vim.o.lines - vim.o.cmdheight - 3, #lines)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "single",
    width = math.max(1, width),
    height = math.max(1, height),
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2) - 1),
  })
  vim.cmd.stopinsert()
  active = { id = id, win = win }

  local function finish(allow)
    if active and active.id == id then
      M.cancel(id)
      pcall(vim.rpcnotify, channel, "dirty_bufs_choice", id, allow)
    end
  end
  for _, key in ipairs({ "y", "Y", "n", "N", "<Esc>", "<C-c>", "<CR>" }) do
    local allow = key == "y" or key == "Y"
    vim.keymap.set("n", key, function()
      finish(allow)
    end, { buffer = buf, nowait = true, silent = true })
  end
  vim.api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(win),
    once = true,
    callback = function()
      if active and active.id == id then
        active = nil
        pcall(vim.rpcnotify, channel, "dirty_bufs_choice", id, false)
      end
    end,
  })
  -- The proxy may exit before it can tell this editor to close the prompt.
  vim.defer_fn(function()
    M.cancel(id)
  end, timeout_ms)
  return "pending"
end

return M
