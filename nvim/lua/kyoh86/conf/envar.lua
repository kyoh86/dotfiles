--- 環境変数設定
local envar = require("kyoh86.lib.envar")

-- browser
local glaze = require("kyoh86.lib.glaze")
glaze.get_async("opener", function(opener)
  envar.set_tmux("BROWSER", opener)
end)
