# WSL で Neovim の内蔵端末を使う

Windows Terminal の既定「1. Neovim / Ubuntu」は、WSL のホームで `/bin/zsh -lic "exec nvim"` を実行し、`main` の `~/.config/nvim` を使う。通常プロファイルで以前の tmux 連携用 nvim-proxy を使っていた場合は、この Neovim で一度 `:NvimProxyUpdate` を実行すると Codex が親の Neovim に接続できる。

## 端末操作

1. ノーマルモードで `tx` は横分割、`tv` は縦分割、`t<Tab>` は新しいタブでシェルを開く。開いているファイルのディレクトリで起動するには、それぞれ `tfx`、`tfv`、`tf<Tab>` を使う。シェルで `exit` すると、その端末のタブや分割も閉じる。
2. 端末入力中も `Ctrl-W` に続けて `h/j/k/l` で隣のウインドウへ移れる。別ウインドウや別タブから戻ると、各端末を離れたときの入力モードまたはノーマルモードに戻る。`Ctrl-Q Ctrl-W` または `Ctrl-W Ctrl-W` で panedit に入り、`v/s` で縦・横分割、`u` で親を選択、`f` で入れ替え、`r` で回転、`q` で終了する。
3. Claude などを分割で使っているときは `Ctrl-\ Ctrl-n` → `:tab split` で同じ端末を一時的に全面表示できる。`:tabclose` で元の分割に戻る。`:hide` で隠した端末は `<leader>fb` のバッファ一覧から選び、`i` で入力を再開する。
4. 現在の作業ディレクトリで Codex を起動するには、横分割なら `tax`（`:Codex`）、縦分割なら `tav`（`:vertical Codex`）、新しいタブなら `ta<Tab>`（`:tab Codex`）を押す。`/quit` で正常終了すると、その分割やタブも閉じる。異常終了時はエラー出力が端末に残る。

## Git の操作

`:Git commit`（`\gcc` または `:GitCommit`）で、現在の作業ディレクトリのステージ済み変更をコミットする。リポジトリに未保存のバッファがあると、既存の pre-commit フックが Neovim に続行確認を表示する。

メッセージ編集は内蔵端末で `git commit` を実行したときと同じ。一時タブでメッセージを書き、ノーマルモードで `\a`（`:Apply`）を押すと確定し、`\c`（`:Cancel`）を押すと取り消して、元のウインドウに戻る。`:write` は下書きの保存で、保存後も取り消せる。`:wq` でも確定できる。

`:Git pull` と `:Git push` は、現在の作業ディレクトリで Git の設定に従って同期する。3つの操作は端末ウインドウを開かずに実行され、結果は通知に表示される。`:Git <Tab>` で候補を補完でき、一意になる `:Git c`、`:Git pul`、`:Git pus` でも実行できる。
