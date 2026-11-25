local M = {}
local fn, api = vim.fn, vim.api

local function resolve(args)
  if args.bufnr ~= nil then
    if args.bufnr > 0 and fn.bufexists(args.bufnr) == 1 then
      return { bufnr = args.bufnr, name = fn.bufname(args.bufnr) }
    end
    return { bufnr = args.bufnr, name = "", reason = "not found" }
  end
  if not args.name or args.name == "" then
    return { bufnr = api.nvim_get_current_buf(), name = fn.bufname("%") }
  end
  local target = vim.trim(args.name)
  if target == "" then
    return { bufnr = 0, name = "", reason = "missing bufnr or name" }
  end
  local found = {}
  for _, buf in ipairs(fn.getbufinfo()) do
    local name = buf.name
    local matches
    if args.match == "exact" then
      matches = name == target
    elseif args.match == "contains" then
      matches = name:find(target, 1, true)
    else
      matches = vim.endswith(name, target)
    end
    if matches then
      table.insert(found, { bufnr = buf.bufnr, name = name })
    end
  end
  if #found == 1 then
    return found[1]
  elseif #found == 0 then
    return { bufnr = 0, name = "", reason = "not found" }
  end
  return { bufnr = 0, name = "", reason = "ambiguous", candidates = found }
end

function M.nvim_buffers(args)
  local buffers = {}
  local prefix = args.dir and args.dir ~= "" and args.dir:gsub("/+$", "") .. "/"
  for _, buf in ipairs(fn.getbufinfo()) do
    local opts = vim.bo[buf.bufnr]
    if buf.name ~= "" and (not prefix or vim.startswith(buf.name, prefix)) and (not args.modifiedOnly or opts.modified) then
      table.insert(buffers, {
        bufnr = buf.bufnr,
        name = buf.name,
        buftype = opts.buftype,
        modified = opts.modified,
        listed = buf.listed == 1,
        loaded = buf.loaded == 1,
      })
      if #buffers == args.limit then
        break
      end
    end
  end
  return { total = #buffers, buffers = buffers }
end

local function disk_buffer(args)
  local result = resolve(args)
  if not result.reason then
    if result.name == "" then
      result.reason = "no name"
    elseif vim.bo[result.bufnr].buftype ~= "" then
      result.reason = "unsupported buftype: " .. vim.bo[result.bufnr].buftype
    end
  end
  return result
end

function M.nvim_reload_buffer(args)
  local result = disk_buffer(args)
  if not result.reason and vim.bo[result.bufnr].modified then
    result.reason = "modified"
  end
  result.reloaded = result.reason == nil
  if result.reloaded then
    fn.bufload(result.bufnr)
    vim.cmd.checktime({ args = { tostring(result.bufnr) } })
  end
  return result
end

function M.nvim_save_buffer(args)
  local result = disk_buffer(args)
  if not result.reason and not vim.bo[result.bufnr].modified then
    result.reason = "not modified"
  end
  result.saved = result.reason == nil
  if result.saved then
    api.nvim_buf_call(result.bufnr, function()
      vim.cmd("silent keepalt keepjumps keepmarks write")
    end)
  end
  return result
end

function M.nvim_get_buffer_content(args)
  local result = resolve(args)
  result.start, result["end"], result.total, result.truncated, result.lines = 0, 0, 0, false, {}
  if result.reason then
    return result
  end
  fn.bufload(result.bufnr)
  local start = args.start or 1
  local last = math.min(args["end"] or math.huge, api.nvim_buf_line_count(result.bufnr))
  result.total = math.max(0, last - start + 1)
  result.start = start
  result["end"] = math.max(start, args["end"] or last)
  local count = math.min(result.total, args.limit or result.total)
  result.truncated = count < result.total
  if count > 0 then
    result.lines = api.nvim_buf_get_lines(result.bufnr, start - 1, start - 1 + count, true)
  end
  return result
end

function M.nvim_open_file(args)
  local path = vim.trim(args.path)
  if path == "" then
    return { bufnr = 0, name = "", opened = false, focused = false, reason = "empty path" }
  end
  if args.focus then
    vim.cmd("edit " .. fn.fnameescape(path))
    return { bufnr = api.nvim_get_current_buf(), name = fn.bufname("%"), opened = true, focused = true }
  end
  local buf = fn.bufnr(path)
  local opened = buf < 0
  if opened then
    buf = fn.bufadd(path)
  end
  fn.bufload(buf)
  return { bufnr = buf, name = fn.bufname(buf), opened = opened, focused = false }
end

function M.nvim_current_buffer()
  local pos = fn.getcurpos()
  return { bufnr = api.nvim_get_current_buf(), name = fn.bufname("%"), modified = vim.bo.modified, cursor = { line = pos[2], col = pos[3] }, cwd = fn.getcwd() }
end

function M.nvim_cwd()
  return { cwd = fn.getcwd() }
end

function M.nvim_current_selection()
  local mode = fn.mode()
  local result = { mode = mode, hasSelection = false, lines = {}, text = "" }
  if mode == "\22" then
    return result
  end
  local first, last, kind
  if mode == "v" or mode == "V" then
    first, last, kind = fn.getpos("v"), fn.getpos("."), mode
  else
    first, last, kind = fn.getpos("'<"), fn.getpos("'>"), fn.visualmode()
  end
  if first[2] == 0 or last[2] == 0 then
    return result
  end
  if first[2] > last[2] or (first[2] == last[2] and first[3] > last[3]) then
    first, last = last, first
  end
  result.hasSelection = true
  result.start = { line = first[2], col = first[3] }
  result["end"] = { line = last[2], col = last[3] }
  result.lines = fn.getregion(first, last, { type = kind == "V" and "V" or "v" })
  result.text = table.concat(result.lines, "\n")
  return result
end

function M.nvim_list_items(args)
  local kind = args.list or "quickfix"
  local info
  local what = { items = 0, title = 0 }
  if kind == "loclist" then
    info = fn.getloclist(args.winid or 0, what)
  else
    info = fn.getqflist(what)
  end
  local list = info.items or {}
  local items = {}
  for i = 1, math.min(#list, args.limit or #list) do
    local item = list[i]
    table.insert(items, {
      bufnr = item.bufnr,
      filename = item.filename or (item.bufnr > 0 and fn.bufname(item.bufnr) or ""),
      lnum = item.lnum,
      col = item.col,
      end_lnum = item.end_lnum,
      end_col = item.end_col,
      text = item.text,
      type = item.type,
      valid = item.valid ~= 0,
    })
  end
  return { list = kind, title = info.title, total = #list, items = items }
end

function M.nvim_diagnostics(args)
  local buf = -1
  if args.bufnr ~= nil or (args.name and args.name ~= "") then
    local result = resolve(args)
    if result.reason then
      return { total = 0, diagnostics = {}, reason = result.reason, candidates = result.candidates }
    end
    buf = result.bufnr
  end
  local diagnostics = require("kyoh86.lib.mcp").diagnostics(buf, args.severity)
  return { total = #diagnostics, diagnostics = diagnostics }
end

local function help_context(tag, context)
  local win = api.nvim_get_current_win()
  local before = {}
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    if vim.bo[api.nvim_win_get_buf(w)].buftype == "help" then
      before[w] = { buf = api.nvim_win_get_buf(w), view = api.nvim_win_call(w, fn.winsaveview) }
    end
  end
  local result = { tag = tag, file = "", path = "", excmd = "", tagfile = "", found = false, line = 0, start = 0, ["end"] = 0, context = {} }
  local ok = pcall(api.nvim_cmd, { cmd = "help", args = { tag }, magic = { bar = false }, mods = { silent = true, keepjumps = true, keepalt = true } }, {})
  if ok then
    local helpwin = api.nvim_get_current_win()
    result.found, result.line, result.path = true, fn.line("."), fn.bufname("%")
    result.file, result.excmd = vim.fs.basename(result.path), "help " .. tag
    result.start, result["end"] = math.max(1, result.line - context), math.min(fn.line("$"), result.line + context)
    result.context = fn.getline(result.start, result["end"])
    local old = before[helpwin]
    if old then
      api.nvim_win_set_buf(helpwin, old.buf)
      fn.winrestview(old.view)
    elseif helpwin ~= win then
      api.nvim_win_close(helpwin, true)
    end
  end
  api.nvim_set_current_win(win)
  return result
end

function M.help_query(args)
  local tags, seen = {}, {}
  for _, tag in ipairs(fn.getcompletion(args.query, "help")) do
    if not seen[tag] and vim.startswith(tag, args.query) then
      seen[tag] = true
      if tag == args.query then
        table.insert(tags, 1, tag)
      else
        table.insert(tags, tag)
      end
    end
  end
  local matches = {}
  for i = 1, math.min(#tags, args.limit or 3) do
    local match = help_context(tags[i], args.context or 4)
    match.matchedBy = tags[i] == args.query and "exact" or "prefix"
    matches[i] = match
  end
  return { query = args.query, total = #tags, matches = matches }
end

return M
