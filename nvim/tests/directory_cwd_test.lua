local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/src/sub", "p")
root = assert(vim.uv.fs_realpath(root))
local source = root .. "/src/sub"
vim.fn.writefile({}, source .. "/note.txt")
vim.fn.mkdir(root .. "/another")
assert(vim.uv.fs_symlink(root .. "/another", root .. "/link", { dir = true }))

local child = vim.fn.jobstart({
  vim.v.progpath,
  "--clean",
  "--headless",
  "--embed",
  "--cmd",
  "luafile " .. vim.fn.fnameescape(vim.fn.fnamemodify("nvim/lua/kyoh86/conf/move.lua", ":p")),
  "src/sub/note.txt",
}, { rpc = true, cwd = root })

local function command(cmd)
  vim.rpcrequest(child, "nvim_command", cmd)
end
local function expect(path, cwd)
  local target = assert(vim.uv.fs_realpath(path))
  assert(
    vim.wait(2000, function()
      local state = vim.rpcrequest(child, "nvim_exec_lua", "return { vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)), vim.fn.getcwd(), vim.fn.haslocaldir(-1, -1, 0) }", {})
      return vim.deep_equal(state, { target, cwd, 0 })
    end),
    "expected " .. path .. " with cwd " .. cwd
  )
end
local function press(key, path, cwd)
  vim.rpcrequest(child, "nvim_input", key)
  expect(path, cwd)
end

local ok, err = xpcall(function()
  expect(source .. "/note.txt", root)
  press("-", source, root)
  press("-", root .. "/src", root)
  press("<CR>", source, root)
  press("<CR>", source .. "/note.txt", root)
  command("edit link")
  expect(root .. "/link", root)

  -- Even opening the current directory must leave the window free to change cwd.
  command("edit .")
  expect(root, root)
  command("tcd src")
  expect(root, root .. "/src")
  command("lcd sub")
  expect(root, source)
  command("call search('^src/$', 'w')")
  press("<CR>", root .. "/src", source)
end, debug.traceback)
vim.fn.jobstop(child)
vim.fn.delete(root, "rf")
assert(ok, err)
print("PASS: browsing directories preserves global, tab and window working directories")
