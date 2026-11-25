local M = {}

local function run(args, opts)
  local result = vim.system(args, opts):wait()
  if result.code ~= 0 then
    error(("%s failed (%d)\n%s"):format(table.concat(args, " "), result.code, vim.trim(result.stderr or "")), 0)
  end
end

local function write_file(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local fd, temporary = assert(vim.uv.fs_mkstemp(path .. ".XXXXXX"))
  vim.uv.fs_close(fd)
  local ok, err = pcall(function()
    assert(vim.fn.writefile(lines, temporary) == 0)
    assert(vim.uv.fs_rename(temporary, path))
  end)
  if not ok then
    vim.uv.fs_unlink(temporary)
    error(err, 0)
  end
end

local function systemd_arg(value)
  return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("%%", "%%%%"):gsub("%$", "$$") .. '"'
end

local function install_systemd(services)
  local dir = vim.fs.joinpath(vim.env.XDG_CONFIG_HOME or (vim.env.HOME .. "/.config"), "systemd", "user")
  for _, service in ipairs(services) do
    local path = vim.fs.joinpath(dir, service.name .. ".service")
    if service.replace or not vim.uv.fs_stat(path) then
      local args = vim.tbl_map(systemd_arg, service.args)
      write_file(path, {
        "[Unit]",
        "Description=" .. service.name,
        "",
        "[Service]",
        "ExecStart=" .. table.concat(args, " "),
        "Restart=on-failure",
        "",
        "[Install]",
        "WantedBy=default.target",
      })
    end
  end
  run({ "systemctl", "--user", "daemon-reload" })
  run({ "systemctl", "--user", "enable", "nvim-proxy.service", "nvim-mcp-proxy.service" })
  run({ "systemctl", "--user", "restart", "nvim-proxy.service" })
  run({ "systemctl", "--user", "start", "nvim-mcp-proxy.service" })
end

local function xml(value)
  return (value:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function install_launchd(services)
  local domain = "gui/" .. vim.uv.getuid()
  for _, service in ipairs(services) do
    local label = "dev.kyoh86." .. service.name
    local target = domain .. "/" .. label
    local path = vim.fs.joinpath(vim.env.HOME, "Library", "LaunchAgents", label .. ".plist")
    local loaded = vim.system({ "launchctl", "print", target }):wait().code == 0
    if service.replace or not vim.uv.fs_stat(path) then
      local args = vim.tbl_map(function(arg)
        return "<string>" .. xml(arg) .. "</string>"
      end, service.args)
      write_file(path, {
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<plist version="1.0"><dict>',
        "<key>Label</key><string>" .. label .. "</string>",
        "<key>ProgramArguments</key><array>" .. table.concat(args) .. "</array>",
        "<key>RunAtLoad</key><true/>",
        "<key>KeepAlive</key><true/>",
        "<key>StandardErrorPath</key><string>" .. xml(vim.env.HOME .. "/Library/Logs/" .. service.name .. ".err.log") .. "</string>",
        "</dict></plist>",
      })
    end
    run({ "launchctl", "enable", target })
    if loaded and service.replace then
      run({ "launchctl", "bootout", target })
      loaded = false
    end
    if not loaded then
      run({ "launchctl", "bootstrap", domain, path })
    end
  end
end

function M.install()
  local platform = vim.uv.os_uname().sysname
  local install = ({ Linux = install_systemd, Darwin = install_launchd })[platform]
  assert(install, "nvim-proxy requires systemd --user or launchd")
  local mcp = assert(vim.api.nvim_get_runtime_file("denops/nvim-mcp-proxy/proxy.ts", false)[1], "MCP server source missing")
  local tools = vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(mcp), "../../../dotfiles-tool"))
  local data = vim.fs.joinpath(vim.fn.stdpath("data"), "nvim-proxy")
  local binary = vim.fs.joinpath(data, "nvim-proxy")
  local deno = vim.deepcopy(vim.g.nvim_proxy_deno_command or { vim.fn.exepath("deno") })
  assert(vim.fn.executable(deno[1]) == 1, "Deno launcher for the MCP service is missing")
  deno[1] = vim.fn.exepath(deno[1])
  vim.list_extend(deno, { "run", "-A", "--no-lock", mcp })
  vim.fn.mkdir(data, "p")
  run({ "go", "build", "-buildvcs=false", "-o", binary, "./nvim-proxy" }, { cwd = tools })
  install({ { name = "nvim-proxy", args = { binary }, replace = true }, { name = "nvim-mcp-proxy", args = deno } })
  vim.notify("nvim-proxy をインストールしました")
end

return M
