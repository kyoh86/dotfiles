--- 環境変数設定
-- browser
local glaze = require("kyoh86.lib.glaze")
glaze.get_async("opener", function(opener)
  vim.env.BROWSER = opener
end)
