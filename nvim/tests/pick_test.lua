-- Run from repository root:
-- nvim --headless -u NONE -i NONE '+luafile nvim/tests/pick_test.lua'
-- NVIM_PICK_PATH / NVIM_EXTRA_PATH can point to isolated plugin checkouts.
vim.opt.rtp:prepend(vim.fn.fnamemodify("nvim", ":p"))
local lazy = vim.fn.stdpath("data") .. "/lazy/"
vim.opt.rtp:prepend(vim.env.NVIM_PICK_PATH or (lazy .. "mini.pick"))
vim.opt.rtp:prepend(vim.env.NVIM_EXTRA_PATH or (lazy .. "mini.extra"))
vim.opt.rtp:prepend(lazy .. "vim-mr")
vim.o.swapfile = false

local P = require("kyoh86.lib.pick")
local pick = require("mini.pick")
local errors = {}
vim.notify = function(message, level)
  if level == vim.log.levels.ERROR then
    errors[#errors + 1] = tostring(message)
  end
end

local function check()
  dofile("nvim/lua/kyoh86/plug/pick.lua").config()
  local count = 0
  for _, entry in pairs(P.registry) do
    count = count + 1
    if entry.key then
      assert(vim.fn.maparg(entry.key, "n") ~= "" or entry.key == "<C-x>y", entry.key)
    end
  end
  assert(count >= 50)
  local timer
  local function interact(start, inspect, keys)
    local attempts = 0
    timer = vim.uv.new_timer()
    timer:start(
      20,
      20,
      vim.schedule_wrap(function()
        attempts = attempts + 1
        local items = pick.get_picker_items()
        if items and #items > 0 then
          timer:stop()
          timer:close()
          P.guard(function()
            inspect(items)
          end)
          vim.api.nvim_input(vim.keycode(keys or "<Esc>"))
        elseif attempts > 150 then
          io.stderr:write("picker timed out\n")
          vim.cmd.cquit()
        end
      end)
    )
    start()
    vim.wait(100, function()
      return false
    end)
    assert(#errors == 0, table.concat(errors, "\n"))
  end

  local file = vim.fn.tempname() .. " spaced.txt"
  vim.fn.writefile({ "fixture" }, file)
  interact(function()
    P.start("Fixture", { { text = "fixture", path = file } })
  end, function(items)
    assert(items[1].path == file)
  end, "<C-v>")
  assert(vim.fn.winnr("$") == 2)
  assert(vim.api.nvim_buf_get_name(0) == file)
  vim.cmd.only()

  local fixture = vim.fn.tempname()
  local cwd = fixture .. "/other project"
  vim.fn.mkdir(cwd, "p")
  local page = { id = 3, result = { data = { { id = "chosen-id", name = vim.NIL, preview = "Agent\nfixture", cwd = cwd } } } }
  vim.fn.writefile({ vim.json.encode(page) }, fixture .. "/page")
  vim.fn.writefile({
    "#!/bin/sh",
    "set -eu",
    'if [ "$1" = resume ]; then pwd > "$AGENTS_FIXTURE/cwd"; read -r cmd; exit 0; fi',
    '[ "$1 $2" = "app-server --stdio" ]',
    "read -r init",
    [[echo '{"id":1,"result":{}}']],
    "read -r initialized",
    "read -r list",
    [[echo '{"id":2,"result":{"data":[{"id":"first-id","name":"First","cwd":"/tmp"}],"nextCursor":"page-two"}}']],
    "sleep 0.1",
    "read -r next_page",
    [[case "$next_page" in *page-two*) cat "$AGENTS_FIXTURE/page";; *) exit 1;; esac]],
    "read -r end",
  }, fixture .. "/codex")
  vim.fn.setfperm(fixture .. "/codex", "rwx------")
  local path = vim.env.PATH
  vim.env.PATH = fixture .. ":" .. path
  vim.env.AGENTS_FIXTURE = fixture
  for _, split in ipairs({ { "<C-s>", "col" }, { "<C-v>", "row" } }) do
    interact(P.registry["codex-agents"].run, function(items)
      assert(#items == 2 and items[1].id == "first-id")
      assert(items[2].text:find("Agent fixture", 1, true) and items[2].cwd == cwd)
    end, "<C-n><C-x>" .. split[1])
    assert(vim.fn.winlayout()[1] == split[2], split[1] .. " opened the wrong split")
    local argv = vim.api.nvim_get_chan_info(vim.bo.channel).argv
    assert(argv[2] == "resume" and argv[3] == "chosen-id", "wrong thread resumed")
    assert(vim.wait(2000, function()
      return vim.fn.getfsize(fixture .. "/cwd") > 0
    end))
    assert(vim.fn.readfile(fixture .. "/cwd")[1] == cwd, "thread started in the wrong directory")
    vim.fn.delete(fixture .. "/cwd")
    vim.cmd("bwipeout!")
  end
  vim.env.PATH = path
  vim.env.AGENTS_FIXTURE = nil
  vim.fn.delete(fixture, "rf")

  local chosen
  interact(function()
    P.start("Action", { { text = "one", id = 1 }, { text = "two", id = 2 } }, {
      actions = { {
        name = "Selected",
        key = "<C-d>",
        run = function(items)
          chosen = items
        end,
      } },
    })
  end, function() end, "<C-a><C-d>")
  assert(#chosen == 2, "Ctrl action must receive marked items")

  chosen = nil
  local previewed
  interact(function()
    P.start("Marked", { "one", "two", "three" }, {
      preview = function(_, item)
        previewed = item
      end,
      choose = function(item)
        chosen = (chosen or "") .. item
      end,
    })
  end, function() end, "<Tab><Tab><C-x><C-n><C-x><C-n><C-q>")
  assert(previewed == "one", "Tab must preview the current item")
  assert(chosen == "onetwo", "Ctrl-q must choose the items marked with Ctrl-x")

  local phase = 0
  timer = vim.uv.new_timer()
  timer:start(
    20,
    20,
    vim.schedule_wrap(function()
      local opts = pick.get_picker_opts()
      if not opts or not pick.get_picker_items() then
        return
      end
      if phase == 0 and opts.source.name == "Parent" then
        phase = 1
        vim.api.nvim_input(vim.keycode("<C-o>"))
      elseif phase == 1 and opts.source.name == "Actions: Parent" then
        phase = 2
        vim.api.nvim_input(vim.keycode("<C-]>"))
      elseif phase == 2 and opts.source.name == "Parent" then
        phase = 3
        timer:stop()
        timer:close()
        vim.api.nvim_input(vim.keycode("<Esc>"))
      end
    end)
  )
  vim.defer_fn(function()
    if phase ~= 3 then
      io.stderr:write("action menu/back navigation timed out\n")
      vim.cmd.cquit()
    end
  end, 3000)
  P.start("Parent", { "one" })
  vim.wait(1000, function()
    return phase == 3
  end)
  assert(phase == 3, "Ctrl-o action menu / Ctrl-] back failed")

  -- An async provider belonging to a closed picker must not affect its successor.
  local delayed
  interact(function()
    P.start("Old", function(update)
      delayed = update
      update({ "old" })
    end)
  end, function() end)
  interact(function()
    P.start("New", { "new" })
  end, function(items)
    delayed({ "stale" })
    assert(pick.get_picker_items()[1] == "new")
  end)

  interact(function()
    P.registry.buffer.run({})
  end, function(items)
    assert(items[1].bufnr)
  end)
  interact(function()
    P.registry["file-hide"].run({})
  end, function(items)
    assert(type(items[1]) == "string")
  end)
  interact(function()
    P.registry["emoji-emoji"].run({})
  end, function(items)
    assert(#items > 1800 and items[1].emoji)
  end)

  local history = require("kyoh86.lib.pick.tools").parse_history({
    ": 1:0;echo one",
    ": 2:0;printf \\",
    "two",
    ": 3:0;echo one",
  })
  assert(#history == 2 and history[1].command == "echo one" and history[2].command == "printf \ntwo")

  local directory = vim.fn.tempname()
  vim.fn.mkdir(directory)
  vim.env.HISTFILE = directory .. "/history"
  vim.fn.writefile({ "print first > result\\", "print second >> result" }, vim.env.HISTFILE)
  vim.cmd.new()
  local shell = vim.fn.jobstart({ "zsh", "-f", "-i" }, { term = true, cwd = directory, env = { PS1 = "READY> ", ZDOTDIR = directory } })
  assert(vim.wait(3000, function()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("READY>", 1, true)
  end))
  interact(function()
    P.registry.zsh_history.run({})
  end, function(items)
    assert(items[1].command == "print first > result\nprint second >> result")
  end, "<CR>")
  local result = directory .. "/result"
  assert(vim.fn.filereadable(result) == 0, "history executed before Enter")
  vim.api.nvim_chan_send(shell, "\r")
  assert(vim.wait(3000, function()
    return vim.fn.filereadable(result) == 1 and #vim.fn.readfile(result) == 2
  end))
  assert(vim.deep_equal(vim.fn.readfile(result), { "first", "second" }))
  vim.fn.jobstop(shell)
  vim.cmd.bwipeout({ bang = true })
  vim.fn.delete(directory, "rf")

  local session = vim.fn.tempname()
  vim.fn.writefile({
    vim.json.encode({ type = "session_meta", payload = { id = "fixture", cwd = "/work/project", timestamp = "2026-01-01" } }),
    "invalid trailing record",
    vim.json.encode({ type = "response_item", payload = { type = "message", role = "user", content = { { text = "hello" } } } }),
  }, session)
  local sessions = require("kyoh86.lib.pick.sessions")
  assert(sessions.read(session, "/work/project").stats.user == 1)
  assert(sessions.read(session, "/work/pro") == nil, "cwd filtering must respect path boundaries")
  assert(vim.deep_equal(P.content("first\n\nlast\n"), { "first", "", "last" }), "content must retain blank lines")
  vim.fn.delete(session)
  vim.fn.delete(file)
  print("PASS: " .. count .. " pickers; split, Ctrl actions, marked selection, stale async results, files/buffers/emoji, history, sessions")
end

local ok, err = xpcall(check, debug.traceback)
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd.cquit()
end
vim.cmd("qa!")
