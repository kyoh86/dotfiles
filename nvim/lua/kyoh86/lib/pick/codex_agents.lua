local P = require("kyoh86.lib.pick")

local function list_threads(update)
  local job, finished, stderr
  local partial, items, id = "", {}, 1
  local function stop(message)
    if finished then
      return
    end
    finished = true
    vim.fn.jobstop(job)
    if message then
      P.notify(message)
    end
  end
  local function send(message)
    vim.fn.chansend(job, vim.json.encode(message) .. "\n")
  end
  local function page(cursor)
    id = id + 1
    send({
      method = "thread/list",
      id = id,
      params = {
        cursor = cursor,
        limit = 100,
        sortKey = "updated_at",
        currentAccountOnly = true,
        modelProviders = {},
        sourceKinds = { "cli", "vscode", "appServer" },
      },
    })
  end
  local function receive(line)
    local ok, reply = pcall(vim.json.decode, line)
    if not ok or type(reply) ~= "table" then
      stop("Codex からの応答を読み取れませんでした")
    elseif reply.method or reply.id ~= id then
      return -- Only handle responses to our pending request.
    elseif reply.error then
      stop(reply.error.message)
    elseif id == 1 then
      send({ method = "initialized" })
      page()
    else
      for _, thread in ipairs(reply.result.data) do
        local title = thread.name
        if type(title) ~= "string" or title == "" then
          title = thread.preview ~= "" and thread.preview or thread.id
        end
        items[#items + 1] = {
          text = title:gsub("%s+", " ") .. "  " .. vim.fn.fnamemodify(thread.cwd, ":~"),
          id = thread.id,
          cwd = thread.cwd,
        }
      end
      if type(reply.result.nextCursor) == "string" then
        page(reply.result.nextCursor)
      else
        -- Replacing selectable items resets mini.pick's cursor and marks.
        update(items)
        stop()
      end
    end
  end

  job = vim.fn.jobstart({ "codex", "app-server", "--stdio" }, {
    on_stdout = function(_, data)
      data[1] = partial .. data[1]
      partial = table.remove(data)
      for _, line in ipairs(data) do
        if finished then
          return
        end
        receive(line)
      end
    end,
    stderr_buffered = true,
    on_stderr = function(_, data)
      stderr = vim.trim(table.concat(data, "\n"))
    end,
    on_exit = function(_, code)
      if not finished then
        finished = true
        P.notify("Codex Agents の一覧を取得できませんでした (" .. code .. ") " .. (stderr or ""))
      end
    end,
  })
  if job <= 0 then
    P.notify("codex app-server を起動できませんでした")
    return
  end
  vim.api.nvim_create_autocmd("User", {
    pattern = "MiniPickStop",
    once = true,
    callback = function()
      stop()
    end,
  })
  send({ method = "initialize", id = id, params = { clientInfo = { name = "nvim_pick", version = "1" } } })
end

return function()
  if vim.fn.executable("codex") == 0 then
    P.notify("codex が PATH に見つかりません")
    return
  end
  P.start("Codex Agents", list_threads, {
    choose = function(item)
      if vim.fn.isdirectory(item.cwd) == 0 then
        P.notify("作業ディレクトリが見つかりません: " .. item.cwd)
        return
      end
      P.terminal({ "codex", "resume", item.id }, item.cwd)
    end,
  })
end
