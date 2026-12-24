local P = require("kyoh86.lib.pick")
local M = {}

local function gh(args, done)
  P.command(vim.list_extend({ "gh" }, args), {}, done or function() end)
end

local function identity(item)
  return item.url:match("^https?://[^/]+/([^/]+/[^/]+)/[^/]+/(%d+)")
end

local function link(item, full)
  local repo, number = identity(item)
  local short = repo and (repo .. "#" .. number) or item.url
  return full and (item.title .. " " .. short) or short
end

function M.issues(opts)
  opts = opts or {}
  local kind, state = opts.kind or "issue", opts.state or "open"
  local args
  if opts.my or opts.search then
    args = { "search", kind == "pr" and "prs" or "issues", "--limit", "500", "--json", "number,title,url,state,body,repository" }
    if opts.my then
      args[#args + 1], args[#args + 2] = kind == "pr" and "--author" or "--involves", "@me"
    end
    if state ~= "all" then
      args[#args + 1], args[#args + 2] = "--state", state
    end
    if opts.query and opts.query ~= "" then
      args[#args + 1] = opts.query
    end
  else
    args = { kind, "list", "--state", state, "--limit", "500", "--json", "number,title,url,state,body" }
    if opts.repo then
      args[#args + 1], args[#args + 2] = "--repo", opts.repo
    end
  end
  P.cli("GitHub " .. kind .. " (" .. state .. ")", vim.list_extend({ "gh" }, args), function(text)
    return vim.tbl_map(function(item)
      item.kind = kind
      item.body = type(item.body) == "string" and item.body or ""
      item.text = link(item) .. " [" .. item.state .. "] " .. item.title
      return item
    end, P.json(text))
  end, {
    choose = kind == "pr" and P.browse or function(item)
      require("kyoh86.lib.github_issue").open(item)
    end,
    preview = function(buf, item)
      P.preview(buf, "# " .. item.title .. "\n\n" .. (item.body or ""), "markdown")
    end,
    actions = {
      { name = "ブラウザで開く", key = "<C-b>", run = P.each(P.browse) },
      {
        name = "本文を編集 (:wで保存)",
        key = "<C-e>",
        run = function(items)
          require("kyoh86.lib.github_issue").edit(items[1])
        end,
      },
      {
        name = "コメント",
        key = "<C-g>",
        run = function(items)
          P.terminal({ "gh", kind, "comment", items[1].url, "--editor" })
        end,
      },
      { name = "リンクを挿入", key = "<C-r>", run = P.each(function(item)
        P.insert(link(item))
      end) },
      { name = "タイトル付きリンクを挿入", key = "<C-f>", run = P.each(function(item)
        P.insert(link(item, true))
      end) },
      { name = "リンクをカーソル前に挿入", key = "<C-u>", run = P.each(function(item)
        P.insert(link(item), true)
      end) },
      { name = "タイトル付きリンクをカーソル前に挿入", run = P.each(function(item)
        P.insert(link(item, true), true)
      end) },
      {
        name = "リンクをyank",
        key = "<C-y>",
        run = function(items)
          vim.fn.setreg(
            '"',
            table.concat(
              vim.tbl_map(function(item)
                return link(item)
              end, items),
              "\n"
            )
          )
        end,
      },
      {
        name = "状態を切替 (open/closed/all)",
        key = "<C-l>",
        run = function()
          M.issues(vim.tbl_extend("force", opts, { state = ({ open = "closed", closed = "all", all = "open" })[state] }))
        end,
      },
      {
        name = "PRをcheckout",
        key = kind == "pr" and "<C-k>" or nil,
        run = function(items)
          if kind == "pr" then
            gh({ "pr", "checkout", items[1].url })
          end
        end,
      },
    },
  })
end

local function notification_item(thread)
  local repo, subject = thread.repository, thread.subject
  local api_url = type(subject.url) == "string" and subject.url or nil
  local number = api_url and api_url:match("/(%d+)$")
  local route = ({ Issue = "issues", PullRequest = "pull" })[subject.type]
  local label = repo.full_name
  local item = { updated = thread.updated_at }
  if route and number then
    label = label .. "#" .. number
    item.url = repo.html_url .. "/" .. route .. "/" .. number
    item.kind = subject.type == "Issue" and "issue" or "pr"
  else
    local origin = repo.html_url:match("^https?://[^/]+")
    item.url = origin .. "/notifications?query=repo%3A" .. repo.full_name
    item.api_url = api_url
  end
  item.text = ("%s [%s · %s] %s"):format(label, subject.type, thread.reason, subject.title)
  return item
end

local function browse_notification(item)
  if not item.api_url then
    return P.browse(item)
  end
  -- Releases and other subjects expose their browser URL on the resource itself.
  P.command({ "gh", "api", item.api_url, "--jq", ".html_url // empty" }, {
    on_error = function()
      P.browse(item)
    end,
  }, function(text)
    local url = vim.trim(text)
    P.browse(url ~= "" and { url = url } or item)
  end)
end

local function notifications()
  P.cli("GitHub Notifications (unread)", { "gh", "api", "notifications?per_page=100", "--paginate", "--slurp" }, function(text)
    local items = {}
    for _, page in ipairs(P.json(text)) do
      vim.list_extend(items, vim.tbl_map(notification_item, page))
    end
    return items
  end, {
    choose = function(item)
      if item.kind == "issue" then
        return require("kyoh86.lib.github_issue").open(item)
      end
      browse_notification(item)
    end,
    preview = function(buf, item)
      P.preview(buf, { item.text, item.updated, item.url })
    end,
    actions = { { name = "ブラウザで開く", key = "<C-b>", run = P.each(browse_notification) } },
  })
end

function M.repos(query)
  if not query then
    return vim.ui.input({ prompt = "GitHub repository query: " }, function(value)
      if value and value ~= "" then
        M.repos(value)
      end
    end)
  end
  P.cli("GitHub repositories", { "gh", "search", "repos", query, "--limit", "100", "--json", "fullName,description,url" }, function(text)
    return vim.tbl_map(function(item)
      item.text = item.fullName .. " " .. (type(item.description) == "string" and item.description or "")
      return item
    end, P.json(text))
  end, { choose = P.browse })
end

local function search(kind)
  vim.ui.input({ prompt = "GitHub query: ", default = "is:open " }, function(query)
    if query and query ~= "" then
      M.issues({ kind = kind, search = true, state = "all", query = query })
    end
  end)
end

function M.setup()
  P.register("github-notifications", "<leader>fghn", "GitHub Notifications", notifications)
  P.register("github-repo-issues", "<leader>fghi", "GitHub Issues", function(opts)
    M.issues(opts)
  end)
  P.register("github-pulls", "<leader>fghp", "GitHub Pull Requests", function()
    M.issues({ kind = "pr" })
  end)
  P.register("github-my-issues", "<leader>fghgi", "GitHub My Issues", function()
    M.issues({ my = true })
  end)
  P.register("github-my-pulls", "<leader>fghgp", "GitHub My Pull Requests", function()
    M.issues({ kind = "pr", my = true })
  end)
  for _, kind in ipairs({ "issue", "pr" }) do
    P.register("github-search-" .. (kind == "pr" and "pulls" or "issues"), nil, "GitHub search " .. kind, function()
      search(kind)
    end)
  end
  P.register("github-repos", nil, "GitHub repositories", function()
    M.repos()
  end)
  P.register("github", "<leader>fgh", "GitHub", function()
    local items = {}
    for _, name in ipairs({ "github-repo-issues", "github-pulls", "github-my-issues", "github-my-pulls", "github-search-issues", "github-search-pulls", "github-repos", "github-notifications" }) do
      items[#items + 1] = { text = name, run = P.registry[name].run }
    end
    P.start("GitHub", items, {
      choose = function(item)
        item.run({})
      end,
    })
  end)
  for command, topic in pairs({ DduSources = "ddu-source", DduFilters = "ddu-filter", DduKinds = "ddu-kind" }) do
    vim.api.nvim_create_user_command(command, function()
      M.repos("topic:" .. topic)
    end, { desc = "GitHub: " .. topic })
  end
end

return M
