local M = {}
local service = require("kyoh86.lib.nvim_proxy_service")
local uv = vim.uv

local function temp(path)
  local fd, file = assert(uv.fs_mkstemp(path .. ".XXXXXX"))
  assert(uv.fs_close(fd))
  return file
end

local function write_file(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = temp(path)
  local ok, err = pcall(function()
    assert(vim.fn.writefile(lines, file) == 0)
    assert(uv.fs_rename(file, path))
  end)
  if not ok then
    uv.fs_unlink(file)
    error(err, 0)
  end
end

local function systemd_arg(value)
  return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("%%", "%%%%"):gsub("%$", "$$") .. '"'
end

local function xml(value)
  return (value:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function write_definition(layout, unit)
  if layout.linux then
    write_file(unit.path, {
      "[Unit]",
      "Description=" .. unit.name,
      "",
      "[Service]",
      "ExecStart=" .. table.concat(vim.tbl_map(systemd_arg, unit.args), " "),
      "Restart=on-failure",
      "",
      "[Install]",
      "WantedBy=default.target",
    })
  else
    local args = vim.tbl_map(function(arg)
      return "<string>" .. xml(arg) .. "</string>"
    end, unit.args)
    write_file(unit.path, {
      '<?xml version="1.0" encoding="UTF-8"?>',
      '<plist version="1.0"><dict>',
      "<key>Label</key><string>" .. unit.label .. "</string>",
      "<key>ProgramArguments</key><array>" .. table.concat(args) .. "</array>",
      "<key>RunAtLoad</key><true/>",
      "<key>KeepAlive</key><true/>",
      "<key>StandardErrorPath</key><string>" .. xml(unit.log .. ".err.log") .. "</string>",
      "</dict></plist>",
    })
  end
end

local function build(binary)
  local plugin = assert(vim.api.nvim_get_runtime_file("plugin/nvim-proxy.lua", false)[1], "nvim-proxy plugin missing")
  local tools = vim.fs.joinpath(vim.fs.dirname(assert(uv.fs_realpath(plugin))), "../../dotfiles-tool")
  local file = temp(binary)
  local ok, err = pcall(function()
    service.run({ "go", "build", "-buildvcs=false", "-o", file, "./nvim-proxy" }, { cwd = tools, text = true })
    assert(uv.fs_rename(file, binary))
  end)
  if not ok then
    uv.fs_unlink(file)
    error(err, 0)
  end
end

local function register(layout)
  if layout.linux then
    service.run({ "systemctl", "--user", "daemon-reload" })
    service.run({ "systemctl", "--user", "enable", layout.services[1].target, layout.services[2].target })
    service.control("restart", layout)
  else
    for _, unit in ipairs(layout.services) do
      service.run({ "launchctl", "enable", unit.target })
      if service.launchd_loaded(unit.target) then
        service.run({ "launchctl", "bootout", unit.target })
      end
      service.run({ "launchctl", "bootstrap", layout.domain, unit.path })
    end
  end
end

function M.install()
  service.locked(function(layout)
    build(layout.binary)
    for _, unit in ipairs(layout.services) do
      write_definition(layout, unit)
    end
    register(layout)
    service.wait_ready()
    local previous = layout.binary .. ".previous"
    if uv.fs_lstat(previous) then
      assert(uv.fs_unlink(previous))
    end
  end)
  vim.notify("nvim-proxy と nvim-mcp-proxy をインストールしました")
end

function M.update()
  service.locked(function(layout)
    local legacy = {}
    for _, unit in ipairs(layout.services) do
      assert(uv.fs_stat(unit.path), unit.path .. " がありません。:NvimProxyInstall を実行してください。")
      local lines = vim.fn.readfile(unit.path)
      if table.concat(lines, "\n"):find("/" .. unit.name .. "/proxy.ts", 1, true) then
        legacy[unit.path] = lines
      end
    end
    local function activate(restore)
      if not next(legacy) then
        service.control("restart", layout)
      else
        for _, unit in ipairs(layout.services) do
          if legacy[unit.path] then
            if restore then
              write_file(unit.path, legacy[unit.path])
            else
              write_definition(layout, unit)
            end
          end
        end
        register(layout)
      end
      service.wait_ready()
    end
    local previous = layout.binary .. ".previous"
    assert(not uv.fs_lstat(previous), "前回の更新の退避ファイルを確認してください: " .. previous)
    local had_binary = uv.fs_stat(layout.binary) ~= nil
    if had_binary then
      assert(uv.fs_copyfile(layout.binary, previous, { excl = true }))
    end
    local built, err = pcall(build, layout.binary)
    if not built then
      if had_binary then
        assert(uv.fs_unlink(previous))
      end
      error(err, 0)
    end
    local started, failure = pcall(activate, false)
    if not started then
      if had_binary then
        assert(uv.fs_rename(previous, layout.binary))
      else
        assert(uv.fs_unlink(layout.binary))
      end
      local restored, restore_error = pcall(activate, true)
      local recovery = restored and "旧構成で再起動しました。" or ("再起動に失敗しました。:NvimProxyInstall で復旧してください。\n" .. tostring(restore_error))
      error(tostring(failure) .. "\n" .. recovery, 0)
    end
    if had_binary then
      assert(uv.fs_unlink(previous))
    end
  end)
  vim.notify("nvim-proxy と nvim-mcp-proxy を更新しました")
end

function M.uninstall()
  service.locked(function(layout)
    local definitions = {}
    for _, unit in ipairs(layout.services) do
      if uv.fs_lstat(unit.path) then
        if layout.linux then
          service.run({ "systemctl", "--user", "disable", "--now", unit.target })
        elseif service.launchd_loaded(unit.target) then
          service.run({ "launchctl", "bootout", unit.target })
        end
        table.insert(definitions, unit.path)
      end
    end
    for _, path in ipairs(definitions) do
      assert(uv.fs_unlink(path))
    end
    if layout.linux and (#definitions > 0 or uv.fs_lstat(layout.binary)) then
      service.run({ "systemctl", "--user", "daemon-reload" })
    end
    for _, path in ipairs({ layout.binary, layout.binary .. ".previous" }) do
      if uv.fs_lstat(path) then
        assert(uv.fs_unlink(path))
      end
    end
  end)
  vim.notify("nvim-proxy と nvim-mcp-proxy をアンインストールしました")
end

return M
