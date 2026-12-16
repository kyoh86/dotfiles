local M = {}

---@class kyoh86.conf.github.CommentTarget
---@field type "issue"|"pr"
---@field repo? string
---@field number number

--- コメントを付ける
---@param target kyoh86.conf.github.CommentTarget
function M.create(target)
  local words = {
    "gh",
    target.type,
    "comment",
    "--editor",
  }
  if target.number then
    table.insert(words, tostring(target.number))
  end
  if target.repo ~= nil then
    table.insert(words, "--repo")
    table.insert(words, target.repo)
  end
  require("kyoh86.lib.pick").terminal(words, nil, "new")
end

return M
