local au = require("kyoh86.lib.autocmd")
au.group("kyoh86.conf.exrc", true):hook("DirChanged", {
  callback = function(args)
    if args.match == "buffer" and vim.bo[args.buf].filetype == "directory" then
      return
    end
    vim.api.nvim_del_autocmd(args.id) -- 最初の作業ディレクトリ変更だけを扱う
    for _, file in ipairs({ ".nvim.lua", ".nvimrc", ".exrc" }) do
      local contents = vim.secure.read(string.format("%s/%s", args.file, file)) --[[@as string|true|nil]]
      if contents == true then
        -- ディレクトリは無視
      elseif contents ~= nil then
        if vim.endswith(file, ".lua") then
          assert(loadstring(contents))()
        else
          vim.cmd(contents)
        end
        break
      end
    end
  end,
})
