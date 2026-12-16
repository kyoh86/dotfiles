--- 作業ディレクトリの Git 状態を表示する

-- Porcelain v1 uses e.g. "## main...origin/main [ahead 3, behind 2]".
---@param line string  A line of the branch in git-status-porcelain
---@return string, string|nil, number, number
local function split_branch_line(line)
  local branch, remote, tracking = line:match("^## (.-)%.%.%.(%S+)%s*(.*)$")
  if branch then
    return branch, remote, tonumber(tracking:match("ahead (%d+)")) or 0, tonumber(tracking:match("behind (%d+)")) or 0
  end
  local name = line:sub(4):gsub("^No commits yet on ", ""):gsub("^Initial commit on ", "")
  return name, nil, 0, 0
end

local function parse_status(stdout)
  local info = { ahead = 0, behind = 0, unmerged = 0, untracked = 0, staged = 0, unstaged = 0, dirty = false }
  for _, file in next, vim.fn.split(stdout, "\n") do
    local staged = string.sub(file, 1, 1)
    local unstaged = string.sub(file, 2, 2)
    local changed = string.sub(file, 1, 2)
    if changed == "##" then
      -- ブランチ名を取得する
      info.branch, info.remote, info.ahead, info.behind = split_branch_line(file)
      info.dirty = info.ahead > 0 or info.behind > 0
    elseif staged == "U" or unstaged == "U" or changed == "AA" or changed == "DD" then
      info.unmerged = info.unmerged + 1
      info.dirty = true
    elseif changed == "??" then
      info.untracked = info.untracked + 1
      info.dirty = true
    else
      if staged ~= " " then
        info.staged = info.staged + 1
        info.dirty = true
      end
      if unstaged ~= " " then
        info.unstaged = info.unstaged + 1
        info.dirty = true
      end
    end
  end
  return info
end

-- Keep Git I/O off the redraw path. Only display results for the active cwd.
local stat, stat_cwd = {}, nil
local running, pending = false, false
local function refresh()
  if running then
    pending = true
    return
  end
  local cwd = vim.fn.getcwd()
  running = true
  local ok = pcall(
    vim.system,
    { "git", "--no-optional-locks", "status", "--porcelain", "--branch", "--ahead-behind", "--untracked-files", "--renames" },
    {
      cwd = cwd,
      env = { LC_ALL = "C" },
      text = true,
    },
    vim.schedule_wrap(function(result)
      running = false
      if vim.fn.getcwd() == cwd then
        stat_cwd = cwd
        stat = result.code == 0 and parse_status(result.stdout) or {}
        vim.cmd.redrawstatus()
      end
      if pending or vim.fn.getcwd() ~= cwd then
        pending = false
        refresh()
      end
    end)
  )
  if not ok then
    running = false
    stat = {}
    vim.cmd.redrawstatus()
  end
end

local group = require("kyoh86.lib.autocmd").group("kyoh86.plug.heirline.git", true)
group:hook({ "DirChanged", "FileChangedShellPost", "FileWritePost", "BufWritePost", "TermLeave" }, { callback = refresh })
group:hook("User", { pattern = "Kyoh86TermNotifReceived:precmd:*", callback = refresh })
vim.fn.timer_start(5000, refresh, { ["repeat"] = -1 })
vim.schedule(refresh)

local function numeric_stat_module(prefix, key)
  return {
    provider = function()
      local s = stat[key]
      if s > 0 then
        return prefix .. s --󰛄 x
      end
    end,
  }
end

local Padding = { provider = " " }

local LocalBranch = {
  provider = function()
    -- local
    if stat.branch ~= nil then
      return "\u{F418}" .. stat.branch:gsub("%%", "%%%%")
    end
  end,
}

local RemoteBranch = {
  provider = function()
    -- remote
    if stat.remote ~= nil then
      return " \u{F427}" .. stat.remote:gsub("%%", "%%%%")
    else
      return " \u{F0674} "
    end
  end,
}

local StatAhead = numeric_stat_module("\u{EAA1}", "ahead") -- x
local StatBehind = numeric_stat_module("\u{EA9A}", "behind") -- x
local StatUnmerged = numeric_stat_module("\u{F06C4} ", "unmerged") --󰛄 x
local StatStaged = numeric_stat_module("\u{F012C} ", "staged") -- 󰄬 x
local StatUnstaged = numeric_stat_module("\u{F0415} ", "unstaged") -- 󰐕 x
local StatUntracked = numeric_stat_module(" \u{F0205} ", "untracked") -- 󰈅 x

local status = {
  {
    {
      -- Git branch
      Padding,
      LocalBranch,
      RemoteBranch,
    },
    Padding,
    {
      -- Git status
      StatAhead,
      StatBehind,
      StatUnmerged,
      StatStaged,
      StatUnstaged,
      StatUntracked,
      Padding,

      hl = { fg = "yellow", bg = "black", bold = true },
      condition = function()
        return stat.dirty
      end,
    },
    condition = function()
      return stat.branch ~= nil and stat_cwd == vim.fn.getcwd()
    end,
  },
}

return status
