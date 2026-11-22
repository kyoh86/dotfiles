# Go 版 nvim-proxy の試用

tmux のレジスタ貼り付けを、セッション単位で Go 版の `POST /getreg` に切り替えられる。ほかの操作は引き続き既存のプロキシを使う。

1. dotfiles の `dotfiles-tool/` で `go run ./nvim-proxy -port 37127` を起動する。
2. 試したい tmux セッションで `tmux set-environment NVIM_PROXY_GETREG_PORT 37127` を実行する。
3. そのセッションで新しいペインを開いて Neovim を起動し、`"ayy` で1行をレジスタ `a` にコピーする。
4. 同じセッションのシェルで `tmux-paste-from-nvim-register a` を実行する。通常の `prefix p` は無名レジスタを貼り付ける。既に起動している tmux には更新した `tmux/clip.conf` を `tmux source-file` で読み込む。

2つのセッションで異なる行をコピーすると、各セッションが自分の Neovim の値を貼り付けることを確認できる。試用を終えるには各セッションで `tmux set-environment -u NVIM_PROXY_GETREG_PORT` を実行し、Go プロセスを終了する。

## 接続と終了

- tmux は HTTP の `X-Nvim-Pid` にセッションの `NVIM_PID` を指定する。共有サーバーは `127.0.0.1` で待ち受け、登録のない PID に対しては 404 を返す。
- Lua は Go が作るユーザー専用の Unix ソケット `$XDG_RUNTIME_DIR/nvim-proxy-<uid>/<port>.sock` に MessagePack-RPC で接続する。両プロセスで同じ `XDG_RUNTIME_DIR` を使う。未設定時は `/tmp` を使う。
- Go は接続した Neovim の `getpid()` で PID を確認し、同じ接続で `getreg()` を呼ぶ。RPC の応答は MessagePack-RPC のリクエスト ID で対応付ける。
- 終了・切断で登録を破棄する。RPC が1.5秒で完了しない場合は接続を閉じて 502 を返す。Lua は2秒ごとにチャネルの状態を確認し、Go の再起動後も接続し直す。

回帰テストは dotfiles のルートで `python3 nvim/tests/nvim_proxy_tmux_test.py` を実行する。Go、Neovim、tmux、jq、curl を使う。
