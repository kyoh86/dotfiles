local api = vim.api
local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "-u", "NONE", "-i", "NONE", "-n" }, { rpc = true })
local function request(method, ...)
  return vim.rpcrequest(child, method, ...)
end
local function command(cmd)
  request("nvim_command", cmd)
end
local function input(keys)
  request("nvim_input", keys)
end
local function expect(win, mode)
  assert(
    vim.wait(2000, function()
      return request("nvim_get_current_win") == win and request("nvim_get_mode").mode == mode
    end),
    ("expected window %d in %s, got %d in %s"):format(win, mode, request("nvim_get_current_win"), request("nvim_get_mode").mode)
  )
end

local ok, err = xpcall(function()
  command("luafile nvim/lua/kyoh86/conf/terminal.lua")
  command("set splitright mouse=a shell=/bin/sh")
  local left = request("nvim_get_current_win")
  command("vnew")
  local right = request("nvim_get_current_win")
  command("terminal")
  input("i")
  expect(right, "t")
  input("<C-w>h")
  expect(left, "n")
  input("<C-w>l")
  expect(right, "t")

  local pos = request("nvim_win_get_position", left)
  request("nvim_input_mouse", "left", "press", "", 0, pos[1], pos[2])
  request("nvim_input_mouse", "left", "release", "", 0, pos[1], pos[2])
  expect(left, "n")
  input("<C-w>l")
  expect(right, "t")

  input([[<C-\><C-n>]])
  expect(right, "nt")
  input("<C-w>h")
  expect(left, "n")
  input("<C-w>l")
  expect(right, "nt")

  command("tabnew")
  local tab = request("nvim_get_current_win")
  command("terminal")
  input("i")
  expect(tab, "t")
  command("tabprevious")
  expect(right, "nt")
  command("tabnext")
  expect(tab, "t")
  command("tabprevious")
  expect(right, "nt")
end, debug.traceback)
vim.fn.jobstop(child)
assert(ok, err)
print("PASS: terminal input and normal modes survive window and tab changes")
