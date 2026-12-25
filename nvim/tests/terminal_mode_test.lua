local bin_dir = vim.fn.tempname()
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
local function click(win)
  local pos = request("nvim_win_get_position", win)
  request("nvim_input_mouse", "left", "press", "", 0, pos[1], pos[2])
  request("nvim_input_mouse", "left", "release", "", 0, pos[1], pos[2])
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
  input("<C-w>H")
  assert(
    vim.wait(2000, function()
      return request("nvim_win_get_position", right)[2] == 0
    end),
    "Ctrl-W H did not move the terminal to the far left"
  )
  expect(right, "t")
  input("<C-w>L")
  assert(
    vim.wait(2000, function()
      return request("nvim_win_get_position", right)[2] > 0
    end),
    "Ctrl-W L did not move the terminal back to the right"
  )
  expect(right, "t")
  input("<C-w>h")
  expect(left, "n")
  input("<C-w>l")
  expect(right, "t")

  click(left)
  expect(left, "n")
  click(right)
  expect(right, "t")

  input([[<C-\><C-n>]])
  expect(right, "nt")
  input("<C-w>h")
  expect(left, "n")
  input("<C-w>l")
  expect(right, "nt")
  click(left)
  expect(left, "n")
  click(right)
  expect(right, "nt")

  command("tabnew")
  local tab = request("nvim_get_current_win")
  command("terminal")
  input("i")
  expect(tab, "t")
  input("<C-w>gT")
  expect(right, "nt")
  input("<C-w>gt")
  expect(tab, "t")
  for _, only in ipairs({ "O", "o", "<C-o>" }) do
    input("<C-w>v")
    assert(
      vim.wait(2000, function()
        return #request("nvim_tabpage_list_wins", 0) == 2
      end),
      "Ctrl-W v did not split the terminal"
    )
    input("<C-w>p")
    expect(tab, "t")
    input("<C-w>" .. only)
    assert(
      vim.wait(2000, function()
        return #request("nvim_tabpage_list_wins", 0) == 1
      end),
      "Ctrl-W " .. only .. " did not close the other window"
    )
    expect(tab, "t")
  end
  command("tabprevious")
  expect(right, "nt")

  command("tabnext")
  expect(tab, "t")
  input("false; exit<CR>")
  expect(right, "nt")
  assert(not request("nvim_win_is_valid", tab), "nonzero shell exit left a dead tab")
  input("i")
  expect(right, "t")
  input("exit<CR>")
  expect(left, "n")
  assert(not request("nvim_win_is_valid", right), "successful shell exit left a dead split")
  assert(not request("nvim_exec2", "messages", { output = true }).output:find("Invalid buffer id", 1, true))

  vim.fn.mkdir(bin_dir, "p")
  local codex = bin_dir .. "/codex"
  vim.fn.writefile({ "#!/bin/sh", "IFS= read -r cmd", '[ "$cmd" = /quit ] && exit 0', "echo codex-failed", "exit 7" }, codex)
  assert(vim.fn.setfperm(codex, "rwx------") == 1)
  request("nvim_exec_lua", "vim.env.PATH = ... .. ':' .. vim.env.PATH", { bin_dir })
  for _, keys in ipairs({ "tax", "tav", "ta<Tab>" }) do
    input(keys)
    assert(
      vim.wait(2000, function()
        return request("nvim_get_mode").mode == "t"
      end),
      keys .. " did not enter terminal mode"
    )
    local win = request("nvim_get_current_win")
    local buf = request("nvim_get_current_buf")
    input("/quit<CR>")
    expect(left, "n")
    assert(not request("nvim_win_is_valid", win), keys .. " left a dead window")
    assert(not request("nvim_buf_is_valid", buf), keys .. " left a dead buffer")
  end

  command("set runtimepath^=nvim")
  command("vnew")
  local resume_win = request("nvim_get_current_win")
  command([[lua require("kyoh86.lib.pick").terminal({ "codex", "resume", "test-id" }, vim.fn.getcwd())]])
  expect(resume_win, "t")
  input("/quit<CR>")
  expect(left, "n")
  assert(not request("nvim_win_is_valid", resume_win), "resumed Codex left a dead window")

  command("Codex")
  input("fail<CR>")
  assert(
    vim.wait(2000, function()
      return request("nvim_eval", "get(b:, 'terminal_exited', 0) && search('codex-failed', 'nw') > 0") == 1
    end),
    "failed Codex output was lost"
  )
  command("bwipeout!")

  command("vnew")
  command("autocmd TermClose * let g:test_exit_status = v:event.status")
  command("terminal echo inspect-me; exit 7")
  assert(vim.wait(2000, function()
    return request("nvim_eval", "get(g:, 'test_exit_status', -1)") == 7
  end))
  assert(request("nvim_eval", "&buftype ==# 'terminal' && search('inspect-me', 'nw') > 0") == 1, "command output was lost")
end, debug.traceback)
vim.fn.jobstop(child)
vim.fn.delete(bin_dir, "rf")
assert(ok, err)
print("PASS: terminal modes survive focus changes, exited shells and successful Codex sessions close, and command output remains available")
