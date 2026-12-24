local function source_version(path)
  local stat, err, code = vim.uv.fs_stat(path)
  if not stat then
    if code == "ENOENT" then
      return false
    end
    error(err, 0)
  end
  return { stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime }
end

vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "BufNewFile" }, {
  group = vim.api.nvim_create_augroup("kyoh86.rename", { clear = true }),
  callback = function(ev)
    local path = vim.api.nvim_buf_get_name(ev.buf)
    if vim.bo[ev.buf].buftype == "" and path ~= "" and not path:match("^%a[%w+.-]*://") then
      vim.b[ev.buf].move_source = { path = path, version = source_version(path) }
    end
  end,
})

--- 現在のファイルの移動
local function rename(e)
  local newname = e.fargs[1]
  local oldname = vim.api.nvim_buf_get_name(0)
  local dest = vim.uv.fs_realpath(newname)
  if dest and dest == vim.uv.fs_realpath(oldname) then
    return
  end
  local source = vim.b.move_source
  if oldname ~= "" and (not source or source.path ~= oldname or not vim.deep_equal(source.version, source_version(oldname))) then
    error("Move cancelled: source changed on disk or has not been read; check the original file", 0)
  end
  vim.cmd("saveas" .. (e.bang and "!" or "") .. " ++p " .. vim.fn.fnameescape(newname))
  if source and source.version and oldname ~= "" then
    if not vim.deep_equal(source.version, source_version(oldname)) then
      error("Destination saved; source changed during the move and was kept", 0)
    end
    assert(vim.uv.fs_unlink(oldname))
  end
  if oldname ~= "" then
    vim.cmd.bdelete({ args = { oldname } })
  end
end

local opt = {
  force = true,
  bang = true,
  bar = true,
  complete = "file",
  nargs = 1,
}
vim.api.nvim_create_user_command("Move", rename, opt)
vim.api.nvim_create_user_command("Rename", rename, opt)
vim.api.nvim_create_user_command("SaveAs", [[echoerr "SaveAs is moved to :Move or :Rename. If you want to COPY the buffer to another file, use :saveas"]], opt)
