# nvim-proxy

Neovim で一度 `:NvimProxyInstall` を実行する。Go と tmux、Linux の systemd ユーザーサービスまたは macOS の launchd を使う。コマンドは Go バイナリを Neovim のデータディレクトリにビルドし、`nvim-proxy`（`127.0.0.1:37125`）と Codex 用の `nvim-mcp-proxy`（`127.0.0.1:37126/mcp`）を登録して起動する。旧版を使っていた場合は、更新した設定で Neovim を起動してから同じコマンドを実行する。ほかの起動済み Neovim も設定の更新後に起動し直す。

いつもどおり tmux セッションを開くと、最初の zsh が Neovim を起動する。Neovim は自分の PID・サーバー名・プロキシ URL をそのセッションに設定する。続いて開くシェルや tmux の操作は同じセッションの Neovim を使う。別の作業は別の tmux セッションを開く。普段の操作にポートの指定は不要。

Codex の接続先は `http://127.0.0.1:37126/mcp`。MCP 用サービスは同じ Go バイナリを `-mcp` で起動する。各ツール呼び出しの `tmux_session` からその時点の `NVIM_PID` を取得し、37125 の `POST /rpc` を通して該当する Neovim の Lua を呼び出す。`nvim_instances` は登録一覧のうちそのセッションの PID に `current: true` を付ける。公開する12ツールの引数と戻り値は [tools.json](tools.json) にある。

## サービスの管理

すべての管理コマンドは Neovim の Lua から実行する。WSL/Linux は systemd ユーザーサービス、macOS はログイン中のユーザーの launchd を使う。導入・更新には Go、稼働確認には curl が必要。

| コマンド | 動作 |
| --- | --- |
| `:NvimProxyInstall` | Go バイナリをビルドし、両サービスの定義を書き込んで登録・起動する。旧 Deno 定義から初めて切り替えるときも使える。 |
| `:NvimProxyUpdate` | 導入済みのバイナリを再ビルドし、置き換えて両サービスを再起動する。旧 Deno を指す登録があれば Go に切り替える。 |
| `:NvimProxyStart` / `:NvimProxyRestart` | 登録済みの両サービスを起動／再起動する。 |
| `:NvimProxyEnsure` | 両方の `/health` を確認し、応答が欠けたら起動を要求して再確認する。通常の Neovim 起動時にも非同期で実行する。`g:nvim_proxy_autostart = 0` で起動時の確認を無効化できる。 |
| `:NvimProxyStatus` / `:checkhealth nvim_proxy` | 両サービスの状態・起動コマンドまたはプログラム・HTTP 応答と、登録された Neovim の PID・ルートを表示する。 |
| `:NvimProxyLog` | Linux は両サービスの journal の直近100件、macOS は各ログの末尾100行を表示する。 |
| `:NvimProxyUninstall` | 両サービスを停止・登録解除し、定義とインストール済みバイナリを削除する。 |

バイナリは `stdpath("data")/nvim-proxy/nvim-proxy`。削除する定義は Linux では `${XDG_CONFIG_HOME:-~/.config}/systemd/user/{nvim-proxy,nvim-mcp-proxy}.service`、macOS では `~/Library/LaunchAgents/dev.kyoh86.{nvim-proxy,nvim-mcp-proxy}.plist`。ログは撤去後も journal または `~/Library/Logs/` に残る。

ビルドは一時ファイルで行い、導入・更新の完了前に両方の `/health` の応答を確認する。更新時に再起動や起動後の稼働確認が失敗した場合は、直前の実行ファイルと移行対象だった旧定義を復元して再起動を試みる。復旧の再起動にも失敗した場合や導入が途中で失敗した場合は、エラーに出た管理コマンドの原因を解決し、`:NvimProxyInstall` を再実行する。撤去が途中で失敗した場合も `:NvimProxyUninstall` を再実行できる。

複数の Neovim からの管理操作は同時に1件だけ実行する。Neovim を強制終了して `service.lock` が残った場合は、そのファイルに記録された PID の Neovim が終了したことを確認してからロックを取り除く。更新中断で同じディレクトリに `nvim-proxy.previous` が残った場合は `:NvimProxyInstall` で再導入できる。

## 動作確認

Neovim で `"ayy` を実行し、1行をレジスタ `a` にコピーする。

1. 同じセッションのシェルで `tmux-paste-from-nvim-register a` を実行する。通常の `prefix p` は無名レジスタを貼り付ける。既に起動している tmux には更新した `tmux/clip.conf` を `tmux source-file` で読み込む。
2. 逆方向を試すには tmux のコピーモードで範囲を選択し、`prefix :` のコマンド欄で `send-keys -X copy-pipe-and-cancel 'tmux-copy-to-nvim-register a'` を実行する。Neovim の `"ap` で選択した文字列を貼り付けられる。
3. シェルのペインで `Ctrl-q` に続けてバッククォートを押すと、そのペインのスクロールバックが同じセッションの Neovim の新しいタブに開く。色付き出力を表示でき、上下キーでコマンド行を移動できる。
4. tmux のコピーモードでファイル名を選択し、`prefix :` のコマンド欄で `send-keys -X copy-pipe-and-cancel 'TMUX_PANE=#{pane_id} tmux-open-in-nvim file right'` を実行する。選択元のペインを基準に相対パスを解決し、Neovim の右分割で開く。`file tab` は新しいタブ、`extra` は既存の外部オープナーを使う。
5. `dotfiles-tool/` で `make dest/tmux-smart-focus` を実行し、起動中の tmux に `tmux/pane.conf` を読み込む。シェルから `Ctrl-w` に続けて `h`・`j`・`k`・`l` で Neovim のペインに入ると、入ってきた側のウィンドウが選ばれる。
6. 同じセッションで新しい zsh のペインを開く。vim-guise が設定した `GUISE_ADDRESS`・`EDITOR`・`VISUAL` が一緒に取り込まれ、`REACT_EDITOR` にも `EDITOR` が入る。任意の変数を試すには Neovim で `:let $PROXY_SAMPLE = 'hello'` を実行し、zsh で `nvim_proxy_import_env PROXY_SAMPLE && print -r -- "$PROXY_SAMPLE"` を実行する。
7. Neovim で `:autocmd User Kyoh86TermNotifReceived:* echom expand('<amatch>')` を実行し、同じ zsh で `false` を実行する。Neovim の `:messages` に `Kyoh86TermNotifReceived:precmd:1::ZmFsc2U` が届く。

並行開発でポートを分けるときは、`dotfiles-tool/` で `go run ./nvim-proxy -port 37127` を起動し、試験専用のセッションを `tmux new-session -e NVIM_PROXY_GO_PORT=37127` で開く。従来の `NVIM_PROXY_GETREG_PORT` も引き続きレジスタ読み取りの試験に使える。

## 接続と終了

- tmux は HTTP の `X-Nvim-Pid` にセッションの `NVIM_PID` を指定する。`/focus-edge` では移動先ペインの `@nvim_proxy_pid` を使うので、同じセッションに複数の Neovim があっても移動先に届く。共有サーバーは `127.0.0.1` で待ち受け、登録のない PID に対しては 404 を返す。
- Lua は Go が作るユーザー専用の Unix ソケット `$XDG_RUNTIME_DIR/nvim-proxy-<uid>/<port>.sock` に MessagePack-RPC で接続する。両プロセスで同じ `XDG_RUNTIME_DIR` を使う。未設定時は `/tmp` を使う。
- zsh は同じディレクトリの `<port>.http.sock` に HTTP で接続し、`NVIM_PID` で Neovim を指定する。`GET /env` はクエリの `name`（繰り返し可）と `names`（カンマ区切り）、`POST /env` はさらに JSON の `{"names":["EDITOR","VISUAL"]}` を受け取り、指定された変数のうち値があるものを返す。ループバック TCP で取得できるのは `GUISE_ADDRESS`・`EDITOR`・`VISUAL` の3つ。ほかの変数の取得にはユーザー専用のソケットを使う。
- `POST /notify` は `{"event":"..."}` を受け取って対象の Neovim の `User` イベントを発火する。zsh はコマンドの終了コードと履歴のコマンド文字列（パディングなしの Base64url）を送る。
- Go は接続した Neovim の `getpid()` で PID を確認し、同じ接続で `getreg()` と `setreg()` を呼ぶ。`POST /setreg` は `{"register":"a","value":"..."}` を受け取り、改行を含む文字列を文字単位のレジスタとして書き込む。JSON 本文の上限は 64 MiB。
- `POST /scratch` は文字列の `text` と任意の `kind`・`format`・`pane`・`cwd`・`title` を受け取る。JSON 本文の上限は 64 MiB。表示とフォーカス移動は Neovim の既存の Lua モジュールが行う。
- `POST /dirty-bufs` は絶対パスの `dir` を受け取る。`git status` は `mode: "status"` で対象ディレクトリ配下の未保存ファイルを取得する。端末からの `git commit` は、未保存ファイルがあると同じセッションの Neovim に一覧を表示する。5秒以内に `y` で続行、`n`・Esc・無応答でコミットを中止する。
- RPC の応答は MessagePack-RPC のリクエスト ID で対応付ける。
- 終了・切断で登録を破棄する。通常の RPC は1.5秒、MCP ツールの処理は最大1分で接続を閉じて 502 を返す。Lua は2秒ごとにチャネルの状態を確認し、Go の再起動後も接続し直す。

回帰テストは dotfiles のルートで `python3 nvim/tests/nvim_proxy_tmux_test.py` を実行する。Go、Neovim、tmux、zsh、jq、curl を使う。

固定ポートと通常の起動順序の回帰テストは `python3 nvim/tests/nvim_proxy_session_test.py` で実行する。一時ディレクトリに生成した2つの Go サービスと、Denops を含まない Neovim を起動する。MCP の初期化・12ツール・セッション終了と Git フックの動作を確認する。Linux で実サービスがポートを使用中なら、依存取得後に `unshare -Urn sh -c 'ip link set lo up && exec python3 nvim/tests/nvim_proxy_session_test.py'` でネットワークを隔離して実行できる。

サービス管理のエラー時の動作は `nvim --headless -u NONE -i NONE -l nvim/tests/nvim_proxy_lifecycle_test.lua` で検証する。一時ディレクトリと systemd・launchd のテスト用コマンドを使う。
