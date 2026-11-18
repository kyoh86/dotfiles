local M = {}
-- Only references and connection settings belong here; never credential values.
local function command()
  if vim.fn.has("wsl") ~= 1 then
    return "op"
  end
  if vim.fn.executable("op.exe") == 1 then
    return "op.exe"
  end
  local user = vim.env.USER or ""
  local paths = vim.fn.glob("/mnt/c/Users/" .. user .. "/AppData/Local/Microsoft/WinGet/Packages/AgileBits.1Password.CLI_*/op.exe", false, true)
  return paths[1] or "op.exe"
end
function M.get()
  return vim.tbl_deep_extend("force", {
    command = command(),
    account = "my.1password.com",
    idle_ms = 600000,
    max_ms = 3600000,
    timeout_ms = 120000,
    docbase = { domain = "wacul", token = "op://CONFIGURE/DocBase/API-Token" },
    inkdrop = { url = "http://127.0.0.1:19840", username = "op://Personal/Inkdrop/LocalServer/UserName", password = "op://Personal/Inkdrop/LocalServer/Password" },
  }, vim.g.service_documents or {})
end
return M
