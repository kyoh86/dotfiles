local palette = require("kyoh86.plug.heirline.palette")
local Mode = require("kyoh86.plug.heirline.mode")
local Git = require("kyoh86.plug.heirline.git")

return {
  init = function(self)
    self.mode_colors = palette.mode_colors()
  end,
  hl = function(self)
    return { fg = "black", bg = self.mode_colors.bright }
  end,
  {
    Mode,
    hl = function(self)
      return { fg = "brightwhite", bg = self.mode_colors.deep }
    end,
  },
  {
    provider = "\u{E0B0}",
    hl = function(self)
      return { fg = self.mode_colors.deep, bg = self.mode_colors.bright }
    end,
  },
  {
    provider = function()
      local cwd = vim.fn.getcwd()
      local name = vim.fs.basename(cwd)
      return "%<" .. (name ~= "" and name or cwd):gsub("%%", "%%%%")
    end,
  },
  { provider = " \u{E0B1}%=" },
  { Git, hl = { fg = "brightwhite", bg = "black", bold = true } },
}
