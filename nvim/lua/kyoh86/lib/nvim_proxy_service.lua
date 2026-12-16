local trial = vim.env.NVIM_APPNAME == "nvterm"
local prefix = trial and "nvterm" or "nvim"
local M = { port = trial and "37225" or "37125", mcp_port = trial and "37226" or "37126" }
local names = { prefix .. "-proxy", prefix .. "-mcp-proxy" }
local urls = { "http://127.0.0.1:" .. M.port, "http://127.0.0.1:" .. M.mcp_port }
local checking = false

function M.layout()
  local platform = vim.uv.os_uname().sysname
  assert(platform == "Linux" or platform == "Darwin", "nvim-proxy requires systemd --user or launchd")
  local config = vim.env.XDG_CONFIG_HOME or vim.fs.joinpath(vim.env.HOME, ".config")
  local layout = { linux = platform == "Linux", domain = "gui/" .. vim.uv.getuid(), services = {} }
  layout.binary = vim.fs.joinpath(vim.fn.stdpath("data"), "nvim-proxy", "nvim-proxy")
  for i, name in ipairs(names) do
    local service = { name = name, args = { layout.binary } }
    if i == 2 then
      table.insert(service.args, "-mcp")
    end
    if trial then
      vim.list_extend(service.args, { "-port", i == 1 and M.port or M.mcp_port })
      if i == 2 then
        vim.list_extend(service.args, { "-proxy-url", urls[1] })
      end
    end
    if layout.linux then
      service.target = name .. ".service"
      service.path = vim.fs.joinpath(config, "systemd/user", service.target)
    else
      service.label = "dev.kyoh86." .. name
      service.target = layout.domain .. "/" .. service.label
      service.path = vim.fs.joinpath(vim.env.HOME, "Library/LaunchAgents", service.label .. ".plist")
      service.log = vim.fs.joinpath(vim.env.HOME, "Library/Logs", name)
    end
    table.insert(layout.services, service)
  end
  return layout
end

-- Start/restart must not race with a build or with unregistering the units.
function M.locked(action, skip_busy)
  local layout = M.layout()
  local dir = vim.fs.dirname(layout.binary)
  vim.fn.mkdir(dir, "p")
  local lock = vim.fs.joinpath(dir, "service.lock")
  local fd, err, code = vim.uv.fs_open(lock, "wx", 384)
  if not fd then
    if code == "EEXIST" then
      if skip_busy then
        return
      end
      error("nvim-proxy の管理操作が進行中です: " .. lock, 0)
    end
    error(err, 0)
  end
  local function release()
    if fd then
      vim.uv.fs_close(fd)
      fd = nil
      assert(vim.uv.fs_unlink(lock))
      vim.uv.fs_rmdir(dir) -- removes only an empty directory
    end
  end
  -- An editor can quit while its automatic start request is in flight.
  local leave = vim.api.nvim_create_autocmd("VimLeavePre", { once = true, callback = release })
  local ok, result = pcall(function()
    assert(vim.uv.fs_write(fd, tostring(vim.fn.getpid()) .. "\n", 0))
    action(layout)
  end)
  pcall(vim.api.nvim_del_autocmd, leave)
  release()
  if not ok then
    error(result, 0)
  end
end

local function outcome(result)
  local output = vim.trim((result.stdout or "") .. "\n" .. (result.stderr or ""))
  if result.code ~= 0 and output == "" then
    output = "exit " .. result.code
  end
  return result.code == 0, output, result.code
end

local function command(args, opts, await)
  opts = opts or { text = true, timeout = 5000 }
  if await then
    return await(function(done)
      local ok, err = pcall(vim.system, args, opts, function(result)
        done(outcome(result))
      end)
      if not ok then
        done(false, tostring(err))
      end
    end)
  end
  local ok, job = pcall(vim.system, args, opts)
  if not ok then
    return false, tostring(job)
  end
  return outcome(job:wait())
end

function M.run(args, opts, await)
  local ok, output = command(args, opts or { text = true }, await)
  if not ok then
    error(table.concat(args, " ") .. "\n" .. output, 0)
  end
end

function M.launchd_loaded(target, await)
  local ok, output, code = command({ "launchctl", "print", target }, nil, await)
  if not ok and code ~= 113 and not output:lower():find("could not find service", 1, true) then
    error("launchctl print " .. target .. "\n" .. output, 0)
  end
  return ok
end

function M.control(action, layout, await)
  if not layout then
    return M.locked(function(current)
      M.control(action, current, await)
    end, await ~= nil)
  end
  if layout.linux then
    local args = { "systemctl", "--user", action, layout.services[1].target, layout.services[2].target }
    M.run(args, nil, await)
  else
    for _, service in ipairs(layout.services) do
      if M.launchd_loaded(service.target, await) then
        local args = { "launchctl", "kickstart" }
        if action == "restart" then
          table.insert(args, "-k")
        end
        table.insert(args, service.target)
        M.run(args, nil, await)
      else
        M.run({ "launchctl", "bootstrap", layout.domain, service.path }, nil, await)
      end
    end
  end
end

local function get(url, done)
  require("kyoh86.lib.http").request({ url = url, timeout_ms = 1000, noproxy = "*" }, function(err, response)
    done(err, response and response.data)
  end)
end

local function probe(done)
  local errors, remaining = {}, #urls
  for i, url in ipairs(urls) do
    get(url .. "/health", function(err, data)
      if err or type(data) ~= "table" or data.status ~= "ok" then
        errors[i] = err or "invalid health response"
      end
      remaining = remaining - 1
      if remaining == 0 then
        done(errors)
      end
    end)
  end
end

-- Service managers acknowledge a start before the Go listeners necessarily bind.
local function ready(done)
  local deadline = vim.uv.hrtime() + 3000000000
  local function check()
    probe(function(errors)
      local i, err = next(errors)
      if not i then
        done()
      elseif vim.uv.hrtime() >= deadline then
        done(names[i] .. " " .. urls[i] .. ": " .. err)
      else
        vim.defer_fn(check, 150)
      end
    end)
  end
  check()
end

function M.wait_ready()
  local finished, failure
  ready(function(err)
    finished, failure = true, err
  end)
  assert(
    vim.wait(5500, function()
      return finished
    end, 20),
    "nvim-proxy health check timed out"
  )
  if failure then
    error(failure, 0)
  end
end

function M.ensure()
  if checking then
    return
  end
  checking = true
  require("kyoh86.lib.async_operation").run(function(await, fail)
    if not next(await(probe)) then
      return
    end
    local ok, err = pcall(M.control, "start", nil, await)
    if not ok then
      fail(tostring(err))
    end
    local failure = await(ready)
    if failure then
      fail(failure)
    end
  end, function(err)
    checking = false
    if err then
      vim.notify(err .. "\n:NvimProxyStatus で確認し、未導入なら :NvimProxyInstall を実行してください。", vim.log.levels.WARN, { title = "nvim-proxy" })
    end
  end)
end

-- Share the same observations between the Ex command and :checkhealth.
function M.report(report)
  local layout = M.layout()
  local checks, routes_done, routes, routes_error
  probe(function(errors)
    checks = errors
  end)
  get(urls[1] .. "/routes", function(err, data)
    routes_done, routes_error, routes = true, err, data
  end)
  for _, service in ipairs(layout.services) do
    local args = layout.linux and { "systemctl", "--user", "show", service.target, "--property=LoadState,ActiveState,SubState,MainPID,ExecStart,FragmentPath" } or { "launchctl", "print", service.target }
    local ok, out = command(args)
    if layout.linux then
      ok = ok and out:match("%f[%w]ActiveState=active%f[%W]") ~= nil
    elseif ok then
      out = "\n" .. out
      local state = out:match("\n%s*state = ([^\n]+)")
      local pid = out:match("\n%s*pid = (%d+)")
      local program = out:match("\n%s*program = ([^\n]+)")
      out = (state or "loaded") .. (pid and " (pid " .. pid .. ")" or "") .. (program and "\n" .. program or "")
      ok = state == "running" or (not state and tonumber(pid or "0") > 0)
    end
    local message = service.name .. " (" .. table.concat(args, " ") .. ")\n" .. out
    if ok then
      report.ok(message)
    else
      report.warn(message)
    end
  end
  vim.wait(2500, function()
    return checks ~= nil and routes_done
  end, 10)
  for i, url in ipairs(urls) do
    local err = checks and checks[i]
    if not checks then
      err = "timeout"
    end
    if err then
      report.warn(names[i] .. " " .. url .. ": " .. err .. "（:NvimProxyStart、未導入なら :NvimProxyInstall）")
    else
      report.ok(names[i] .. " " .. url .. "/health")
    end
  end
  if type(routes) ~= "table" or not vim.islist(routes) then
    report.warn("/routes: " .. (routes_error or "invalid or missing response"))
    return
  end
  report.info(("routes: %d"):format(#routes))
  for _, entry in ipairs(routes) do
    if type(entry) ~= "table" or type(entry.pid) ~= "number" or type(entry.routes) ~= "table" then
      report.warn("invalid /routes entry")
      return
    end
    for _, path in ipairs(vim.fn.sort(vim.tbl_keys(entry.routes))) do
      report.info(("pid %s %s -> %s"):format(entry.pid, path, entry.routes[path]))
    end
  end
end

function M.log()
  local layout = M.layout()
  local args = {}
  if layout.linux then
    args = { "journalctl", "--user", "-n", "100", "--no-pager" }
    for _, service in ipairs(layout.services) do
      vim.list_extend(args, { "-u", service.target })
    end
  else
    args = { "tail", "-n", "100" }
    for _, service in ipairs(layout.services) do
      for _, suffix in ipairs({ ".err.log", ".log" }) do
        local file = service.log .. suffix
        if vim.uv.fs_stat(file) then
          table.insert(args, file)
        end
      end
    end
    if #args == 3 then
      return "サービスのログはまだありません。"
    end
  end
  local ok, output = command(args)
  if not ok then
    error(table.concat(args, " ") .. "\n" .. output, 0)
  end
  return table.concat(args, " ") .. "\n" .. output
end

return M
