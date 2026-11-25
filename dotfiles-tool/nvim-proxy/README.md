# Go 版 nvim-proxy の試用

tmux のペイン操作と、zsh からの Neovim 連携をセッション単位で Go 版に切り替えられる。

1. dotfiles の `dotfiles-tool/` で `go run ./nvim-proxy -port 37127` を起動する。
2. 試したい tmux セッションで `tmux set-environment NVIM_PROXY_GO_PORT 37127` を実行する。
3. そのセッションで新しいペインを開いて Neovim を起動し、`"ayy` で1行をレジスタ `a` にコピーする。
4. 同じセッションのシェルで `tmux-paste-from-nvim-register a` を実行する。通常の `prefix p` は無名レジスタを貼り付ける。既に起動している tmux には更新した `tmux/clip.conf` を `tmux source-file` で読み込む。
5. 逆方向を試すには tmux のコピーモードで範囲を選択し、`prefix :` のコマンド欄で `send-keys -X copy-pipe-and-cancel 'tmux-copy-to-nvim-register a'` を実行する。Neovim の `"ap` で選択した文字列を貼り付けられる。
6. シェルのペインで `Ctrl-q` に続けてバッククォートを押すと、そのペインのスクロールバックが同じセッションの Neovim の新しいタブに開く。色付き出力を表示でき、上下キーでコマンド行を移動できる。
7. tmux のコピーモードでファイル名を選択し、`prefix :` のコマンド欄で `send-keys -X copy-pipe-and-cancel 'TMUX_PANE=#{pane_id} tmux-open-in-nvim file right'` を実行する。選択元のペインを基準に相対パスを解決し、Neovim の右分割で開く。`file tab` は新しいタブ、`extra` は既存の外部オープナーを使う。
8. `dotfiles-tool/` で `make dest/tmux-smart-focus` を実行し、起動中の tmux に `tmux/pane.conf` を読み込む。シェルから `Ctrl-w` に続けて `h`・`j`・`k`・`l` で Neovim のペインに入ると、入ってきた側のウィンドウが選ばれる。
9. 同じセッションで新しい zsh のペインを開く。vim-guise が設定した `GUISE_ADDRESS`・`EDITOR`・`VISUAL` が一緒に取り込まれ、`REACT_EDITOR` にも `EDITOR` が入る。任意の変数を試すには Neovim で `:let $PROXY_SAMPLE = 'hello'` を実行し、zsh で `nvim_proxy_import_env PROXY_SAMPLE && print -r -- "$PROXY_SAMPLE"` を実行する。
10. Neovim で `:autocmd User Kyoh86TermNotifReceived:* echom expand('<amatch>')` を実行し、同じ zsh で `false` を実行する。Neovim の `:messages` に `Kyoh86TermNotifReceived:precmd:1::ZmFsc2U` が届く。

従来の `NVIM_PROXY_GETREG_PORT` だけを設定したセッションではレジスタの読み取りだけが Go を使う。ほかのプロキシ呼び出しは `NVIM_PROXY_URL` を使い、フォーカス移動は従来どおり `NVIM_SERVER_NAME` への直接接続を優先する。両方を設定すると `NVIM_PROXY_GO_PORT` が優先される。試用を終えるには各セッションで `tmux set-environment -u NVIM_PROXY_GO_PORT` を実行する。旧設定も使っていた場合は同様に解除してから Go プロセスを終了する。

## 接続と終了

- tmux は HTTP の `X-Nvim-Pid` にセッションの `NVIM_PID` を指定する。`/focus-edge` では移動先ペインの `@nvim_proxy_pid` を使うので、同じセッションに複数の Neovim があっても移動先に届く。共有サーバーは `127.0.0.1` で待ち受け、登録のない PID に対しては 404 を返す。
- Lua は Go が作るユーザー専用の Unix ソケット `$XDG_RUNTIME_DIR/nvim-proxy-<uid>/<port>.sock` に MessagePack-RPC で接続する。両プロセスで同じ `XDG_RUNTIME_DIR` を使う。未設定時は `/tmp` を使う。
- zsh は同じディレクトリの `<port>.http.sock` に HTTP で接続し、`NVIM_PID` で Neovim を指定する。`GET /env` はクエリの `name`（繰り返し可）と `names`（カンマ区切り）、`POST /env` はさらに JSON の `{"names":["EDITOR","VISUAL"]}` を受け取り、指定された変数のうち値があるものを返す。ループバック TCP で取得できるのは `GUISE_ADDRESS`・`EDITOR`・`VISUAL` の3つ。ほかの変数の取得にはユーザー専用のソケットを使う。
- `POST /notify` は `{"event":"..."}` を受け取って対象の Neovim の `User` イベントを発火する。zsh はコマンドの終了コードと履歴のコマンド文字列（パディングなしの Base64url）を送る。
- Go は接続した Neovim の `getpid()` で PID を確認し、同じ接続で `getreg()` と `setreg()` を呼ぶ。`POST /setreg` は `{"register":"a","value":"..."}` を受け取り、改行を含む文字列を文字単位のレジスタとして書き込む。JSON 本文の上限は 64 MiB。
- `POST /scratch` は文字列の `text` と任意の `kind`・`format`・`pane`・`cwd`・`title` を受け取る。JSON 本文の上限は 64 MiB。表示とフォーカス移動は Neovim の既存の Lua モジュールが行う。
- RPC の応答は MessagePack-RPC のリクエスト ID で対応付ける。
- 終了・切断で登録を破棄する。RPC が1.5秒で完了しない場合は接続を閉じて 502 を返す。Lua は2秒ごとにチャネルの状態を確認し、Go の再起動後も接続し直す。

回帰テストは dotfiles のルートで `python3 nvim/tests/nvim_proxy_tmux_test.py` を実行する。Go、Neovim、tmux、zsh、jq、curl を使う。
