local M = {}
-- Only references and connection settings belong here; never credential values.
function M.get()
  return vim.tbl_deep_extend("force", {
    command = vim.fn.has("wsl") == 1 and "op.exe" or "op",
    account = "",
    idle_ms = 600000,
    max_ms = 3600000,
    timeout_ms = 120000,
    docbase = { domain = "wacul", token = "" },
    inkdrop = { url = "http://127.0.0.1:19840", username = "", password = "" },
  }, vim.g.service_documents or {})
end
return M
