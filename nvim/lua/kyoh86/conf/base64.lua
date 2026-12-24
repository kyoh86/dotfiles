local function decode_line(line)
  local padding = -#line % 4
  if padding > 0 then
    line = line .. string.rep("=", padding)
  end
  return vim.base64.decode(line)
end

local function encode_line(line, bang)
  if bang then
    return (vim.base64.encode(line):gsub("=+$", ""))
  end
  return vim.base64.encode(line)
end

vim.api.nvim_create_user_command("Base64Decode", function(args)
  local lines = vim.fn.getline(args.line1, args.line2)
  for _, line in ipairs(lines) do
    vim.print(decode_line(line))
  end
end, { force = true, range = true, nargs = 0 })

vim.api.nvim_create_user_command("Base64Encode", function(args)
  local lines = vim.fn.getline(args.line1, args.line2)
  for _, line in ipairs(lines) do
    vim.print(encode_line(line, args.bang))
  end
end, { force = true, range = true, nargs = 0, bang = true })
