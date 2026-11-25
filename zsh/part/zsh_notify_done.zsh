# コマンドの終了をNeovim側に通知する
#
# 環境変数の設定: nvim-proxy
# autocmdを受けてHeirlineの更新をしてる: ../../nvim/lua/kyoh86/plug/heirline/git.lua
# autocmdを受けて処理の終了を通知してる: ../../nvim/lua/kyoh86/conf/zsh_result.lua
if [[ -n "${NVIM_PROXY_GO_PORT:-${NVIM_PROXY_URL:-}}" && -n "${NVIM_PID:-}" ]]; then
  function _notify_precmd_to_nvim() {
    local exit_code=$?
    printf '%s' "${history[$((HISTCMD-1))]-}" |
      jq -Rsc --arg code "$exit_code" '
        (@base64 | gsub("\\+"; "-") | gsub("/"; "_") | sub("=+$"; "")) as $cmd
        | {event: "Kyoh86TermNotifReceived:precmd:\($code)::\($cmd)"}
      ' | _nvim_proxy_post notify >/dev/null || return 0
  }
  add-zsh-hook precmd _notify_precmd_to_nvim
fi
