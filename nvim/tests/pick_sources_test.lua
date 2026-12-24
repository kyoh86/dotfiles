-- Read-only source fixtures. No external API calls or real actions are executed.
vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local lazy = vim.fn.stdpath("data") .. "/lazy/"
vim.opt.rtp:prepend(vim.env.NVIM_PICK_PATH or (lazy .. "mini.pick"))
vim.opt.rtp:prepend(vim.env.NVIM_EXTRA_PATH or (lazy .. "mini.extra"))

local function check()
  local P = require("kyoh86.lib.pick")
  require("mini.pick").setup()
  P.setup()
  local captured, commands = {}, {}
  local repo = { full_name = "owner/repo", html_url = "https://example.test/owner/repo" }
  local api = "https://example.test/api/v3/repos/owner/repo/"
  local function thread(kind, path, reason)
    return { repository = repo, subject = { type = kind, title = "Fixture", url = path and api .. path or vim.NIL }, reason = reason, updated_at = "2026-10-18T00:00:00Z" }
  end
  local notification_pages = {
    { thread("Issue", "issues/3", "mention"), thread("PullRequest", "pulls/4", "review_requested") },
    { thread("Release", "releases/5", "subscribed"), thread("CheckSuite", nil, "ci_activity") },
  }
  P.start = function(name, items, opts)
    captured = { name = name, opts = opts or {} }
    if type(items) == "function" then
      items(function(values)
        captured.items = values
      end)
    else
      captured.items = items
    end
  end
  P.command = function(argv, _, callback)
    commands[#commands + 1] = argv
    local text
    if argv[1] == "aws" then
      text = "first\nsecond\n"
    elseif argv[1] == "gogh" then
      if argv[2] == "worktree" then
        text = vim.json.encode({ repo = "github.com/owner/repo", branch = "main", path = "/tmp/repo" }) .. "\n"
      elseif argv[2] == "repos" then
        text = vim.json.encode({ spec = { host = "github.com", owner = "owner", name = "repo" }, url = "https://github.com/owner/repo" }) .. "\n"
      else
        text = vim.json.encode({ fullPath = "/tmp/repo", path = "github.com/owner/repo", host = "github.com", owner = "owner", name = "repo" }) .. "\n"
      end
    elseif argv[1] == "gh" then
      if argv[2] == "api" and argv[3] == "notifications?per_page=100" then
        assert(vim.list_contains(argv, "--paginate") and vim.list_contains(argv, "--slurp"))
        text = vim.json.encode(notification_pages)
      elseif argv[2] == "api" then
        assert(argv[3] == api .. "releases/5")
        text = repo.html_url .. "/releases/tag/v1\n"
      elseif vim.list_contains(argv, "repos") then
        text = vim.json.encode({ { fullName = "owner/repo", description = vim.NIL, url = "https://github.com/owner/repo" } })
      else
        text = vim.json.encode({ { number = 1, title = "Fixture", url = "https://github.com/owner/repo/issues/1", state = "open", body = vim.NIL } })
      end
    elseif argv[1] == "git" then
      if vim.list_contains(argv, "status") then
        text = "R  new name.txt\0old name.txt\0?? untracked.txt\0"
      elseif vim.list_contains(argv, "for-each-ref") then
        text = "*\trefs/heads/main\tmain\torigin/main\tAuthor\t2026-10-18\n"
      elseif vim.list_contains(argv, "diff-tree") then
        text = "nested/file name.txt\0"
      else
        text = "abcdef123456\t2026-10-18\tAuthor\tSubject\n"
      end
    else
      error("Unexpected command: " .. vim.inspect(argv))
    end
    callback(text)
  end
  vim.ui.input = function(_, on_input)
    on_input("fixture")
  end
  local function service_request(service, _, resource, _, callback)
    local items
    if service == "docbase" then
      items = { { id = 1, title = "post", body = "body" } }
    elseif resource == "notes" then
      items = { { _id = "note:1", title = "note", body = "body", bookId = "book:1", tags = { "tag:1" }, status = "active" } }
    else
      items = { { _id = "book:1", name = "fixture" } }
    end
    callback(nil, items)
  end
  for _, service in ipairs({ "docbase", "inkdrop" }) do
    require("kyoh86.lib." .. service).request = function(...)
      return service_request(service, ...)
    end
  end
  local count = 0
  for _, name in ipairs({
    "aws-profile",
    "gogh-project",
    "gogh-worktree",
    "gogh-repo",
    "github-repo-issues",
    "github-pulls",
    "github-my-issues",
    "github-my-pulls",
    "github-search-issues",
    "github-search-pulls",
    "github-repos",
    "github-notifications",
    "docbase_posts",
    "docbase_templates",
    "inkdrop_note",
    "inkdrop_book",
    "inkdrop_tag",
    "inkdrop_status",
    "git-status",
    "git-branch",
    "git-log",
    "git-diff-tree",
  }) do
    P.registry[name].run({})
    assert(captured.items and #captured.items > 0, name .. " returned no fixture items")
    local used = {}
    for _, action in ipairs(captured.opts.actions or {}) do
      if action.key then
        local chord = vim.keycode(action.key)
        assert(not used[chord], name .. ": duplicate chord " .. action.key)
        assert(action.key:match("^<C%-"), name .. ": action must use Ctrl")
        assert(chord ~= vim.keycode("<Tab>") and chord ~= vim.keycode("<CR>"), name .. ": terminal alias collision")
        used[chord] = true
      end
    end
    if name == "git-status" then
      assert(#captured.items == 2 and captured.items[1].path:match("new name.txt$"), "rename parsing consumed another status entry")
    elseif name == "github-notifications" then
      assert(#captured.items == 4)
      local issue, pr, release, check = unpack(captured.items)
      assert(issue.text == "owner/repo#3 [Issue · mention] Fixture")
      local viewer = require("kyoh86.lib.github_issue")
      local original_open, original_browse = viewer.open, P.browse
      local opened, browsed
      viewer.open = function(item)
        opened = item.url
      end
      P.browse = function(item)
        browsed = item.url
      end
      captured.opts.choose(issue)
      assert(opened == repo.html_url .. "/issues/3")
      captured.opts.choose(pr)
      assert(browsed == repo.html_url .. "/pull/4")
      captured.opts.choose(release)
      assert(browsed == repo.html_url .. "/releases/tag/v1")
      captured.opts.choose(check)
      assert(browsed == "https://example.test/notifications?query=repo%3Aowner/repo")
      viewer.open, P.browse = original_open, original_browse
      notification_pages = { {} }
      P.registry[name].run({})
      assert(#captured.items == 0, "empty inbox should produce zero candidates")
    elseif name == "gogh-project" then
      assert(captured.items[1].path == "/tmp/repo", "single-object NDJSON must work")
    elseif name == "docbase_templates" then
      assert(captured.items[1].path == "docbase://new-post;domain=wacul&template=1")
    end
    count = count + 1
  end
  local Pservices = require("kyoh86.lib.inkdrop.picker")
  Pservices.notes({ book = "missing" })
  assert(#captured.items == 0, "Inkdrop book filter must exclude other notes")
  Pservices.notes({ tag = "tag:1", status = "active" })
  assert(#captured.items == 1)
  print("PASS: " .. count .. " source fixtures; Ctrl chord checks, Git renames, gogh NDJSON, Inkdrop filters, service URIs")
end

local ok, err = xpcall(check, debug.traceback)
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd.cquit()
end
vim.cmd("qa!")
