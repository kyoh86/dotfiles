-- Run with nvim --headless -u NONE -i NONE -l nvim/tests/nvim_proxy_lifecycle_test.lua
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
local root = vim.fn.tempname()
local uv, fn = vim.uv, vim.fn
local system, uname = vim.system, uv.os_uname
vim.notify = function() end
-- Exercise the public Ex commands without connecting this test editor to the live proxy.
require("kyoh86.lib.nvim_proxy").connect = function() end
vim.g.nvim_proxy_autostart = 0
vim.cmd.runtime("plugin/nvim-proxy.lua")

local function expect_error(command, text)
  local ok, err = pcall(vim.cmd, command)
  assert(not ok and tostring(err):find(text, 1, true), tostring(err))
end

local function verify(platform)
  vim.env.HOME = root .. "/" .. platform .. " home"
  vim.env.XDG_DATA_HOME = vim.env.HOME .. "/data"
  vim.env.XDG_CONFIG_HOME = vim.env.HOME .. "/config"
  uv.os_uname = function()
    return { sysname = platform }
  end
  local layout = require("kyoh86.lib.nvim_proxy_service").layout()
  assert(vim.startswith(layout.binary, root .. "/"))
  local dir = vim.fs.dirname(layout.binary)
  local main, mcp = unpack(layout.services)
  local loaded, calls = {}, {}
  local reject_version
  package.loaded["kyoh86.lib.http"] = {
    request = function(opts, done)
      if reject_version and opts.url:find("37126", 1, true) and fn.readfile(layout.binary)[1] == reject_version then
        done("unavailable")
      else
        done(nil, { data = vim.endswith(opts.url, "/routes") and {} or { status = "ok" } })
      end
    end,
  }
  local version, failure = "first", nil
  vim.system = function(args, opts)
    local key = table.concat(args, " ")
    table.insert(calls, key)
    local code, out = 0, ""
    if args[1] ~= "go" and failure and key:find(failure, 1, true) then
      code, out, failure = 1, "fixture failure", nil
    elseif args[1] == "go" then
      assert(args[2] == "build" and args[4] == "-o" and args[5] ~= layout.binary)
      fn.writefile({ version }, args[5])
    elseif args[1] == "launchctl" then
      local action, target = args[2], args[#args]
      if action == "bootstrap" then
        assert(fn.filereadable(target) == 1)
        local label = vim.fs.basename(target):gsub("%.plist$", "")
        loaded[layout.domain .. "/" .. label] = true
      elseif action == "bootout" then
        assert(loaded[target])
        loaded[target] = nil
      elseif action == "print" then
        if loaded[target] then
          out = "\n state = running\n pid = 123\n"
        else
          code, out = 113, "Could not find service"
        end
      elseif action == "kickstart" then
        assert(loaded[target])
      end
    elseif args[1] == "tail" then
      return system(args, opts)
    elseif args[1] == "journalctl" then
      out = "fixture journal"
    else
      assert(args[1] == "systemctl", key)
      if args[3] == "show" then
        out = "ActiveState=active\nSubState=running"
      end
    end
    if args[1] == "go" and failure and key:find(failure, 1, true) then
      code, out, failure = 1, "fixture failure", nil
    end
    return {
      wait = function()
        return { code = code, stdout = out }
      end,
    }
  end
  local function called(text)
    return table.concat(calls, "\n"):find(text, 1, true) ~= nil
  end

  expect_error("NvimProxyUpdate", ":NvimProxyInstall")
  vim.cmd.NvimProxyInstall()
  assert(fn.readfile(layout.binary)[1] == "first")
  assert(table.concat(fn.readfile(mcp.path), "\n"):find("-mcp", 1, true))
  calls = {}
  vim.cmd.NvimProxyStart()
  vim.cmd.NvimProxyRestart()
  if layout.linux then
    assert(called("--user start " .. main.target .. " " .. mcp.target))
    assert(called("--user restart " .. main.target .. " " .. mcp.target))
  else
    assert(called("kickstart " .. main.target) and called("kickstart " .. mcp.target))
    assert(called("kickstart -k " .. main.target) and called("kickstart -k " .. mcp.target))
    fn.mkdir(vim.fs.dirname(main.log), "p")
    fn.writefile({ "fixture editor log" }, main.log .. ".err.log")
    fn.writefile({ "fixture mcp log" }, mcp.log .. ".err.log")
  end
  local status = fn.execute("NvimProxyStatus")
  assert(not status:find("WARNING", 1, true) and status:find("routes: 0", 1, true), status)
  local logs = fn.execute("NvimProxyLog")
  if layout.linux then
    assert(called("-u " .. main.target .. " -u " .. mcp.target) and logs:find("fixture journal", 1, true))
  else
    assert(logs:find("fixture editor log", 1, true) and logs:find("fixture mcp log", 1, true))
  end

  version = "second"
  failure = "go build"
  expect_error("NvimProxyUpdate", "fixture failure")
  assert(fn.readfile(layout.binary)[1] == "first")
  local function fail_restart()
    failure = layout.linux and "--user restart" or "kickstart -k"
  end
  fail_restart()
  expect_error("NvimProxyUpdate", "旧構成で再起動しました")
  assert(fn.readfile(layout.binary)[1] == "first")
  assert(not uv.fs_stat(layout.binary .. ".previous"))
  vim.cmd.NvimProxyUpdate()
  assert(fn.readfile(layout.binary)[1] == "second")

  if layout.linux then
    version, reject_version = "does not listen", "does not listen"
    expect_error("NvimProxyUpdate", "37126")
    assert(fn.readfile(layout.binary)[1] == "second")
  end

  -- Upgrade a mixed installation. If activation fails, restore its old definition too.
  local legacy = "deno run /old/denops/nvim-mcp-proxy/proxy.ts"
  fn.writefile({ legacy }, mcp.path)
  version = "third"
  failure = layout.linux and "--user restart" or "bootstrap"
  expect_error("NvimProxyUpdate", "旧構成で再起動しました")
  assert(fn.readfile(layout.binary)[1] == "second" and fn.readfile(mcp.path)[1] == legacy)
  vim.cmd.NvimProxyUpdate()
  assert(fn.readfile(layout.binary)[1] == "third")
  assert(table.concat(fn.readfile(mcp.path), "\n"):find("-mcp", 1, true))

  local lock = dir .. "/service.lock"
  fn.writefile({ "another editor" }, lock)
  expect_error("NvimProxyUninstall", lock)
  assert(fn.readfile(layout.binary)[1] == "third")
  assert(uv.fs_unlink(lock))

  -- A partial uninstall can be retried. Keep unrelated files beside both managed paths.
  fn.writefile({ "keep" }, dir .. "/unrelated")
  local neighbor = vim.fs.dirname(main.path) .. "/unrelated"
  fn.writefile({ "keep" }, neighbor)
  failure = layout.linux and ("disable --now " .. mcp.target) or ("bootout " .. mcp.target)
  expect_error("NvimProxyUninstall", "fixture failure")
  assert(uv.fs_stat(main.path) and uv.fs_stat(mcp.path) and uv.fs_stat(layout.binary))
  vim.cmd.NvimProxyUninstall()
  vim.cmd.NvimProxyUninstall()
  assert(not uv.fs_stat(main.path) and not uv.fs_stat(mcp.path) and not uv.fs_stat(layout.binary))
  assert(fn.readfile(neighbor)[1] == "keep" and fn.readfile(dir .. "/unrelated")[1] == "keep")
end

local ok, err = xpcall(function()
  verify("Linux")
  verify("Darwin")
end, debug.traceback)
vim.system, uv.os_uname = system, uname
fn.delete(root, "rf")
assert(ok, err)
print("PASS: Linux and macOS service commands, update rollback and uninstall retries")
