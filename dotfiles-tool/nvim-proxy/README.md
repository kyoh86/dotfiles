# nvim-proxy

Neovim で一度 `:NvimProxyInstall` を実行する。Go と tmux、Linux の systemd ユーザーサービスまたは macOS の launchd を使う。コマンドは Go バイナリを Neovim のデータディレクトリにビルドし、`nvim-proxy`（`127.0.0.1:37125`）と Codex 用の `nvim-mcp-proxy`（`127.0.0.1:37126/mcp`）を登録して起動する。旧版を使っていた場合は、更新した設定で Neovim を起動してから同じコマンドを実行する。ほかの起動済み Neovim も設定の更新後に起動し直す。

いつもどおり tmux セッションを開くと、最初の zsh が Neovim を起動する。Neovim は自分の PID・サーバー名・プロキシ URL をそのセッションに設定する。続いて開くシェルや tmux の操作は同じセッションの Neovim を使う。別の作業は別の tmux セッションを開く。普段の操作にポートの指定は不要。

Codex の接続先は `http://127.0.0.1:37126/mcp`。MCP 用サービスは同じ Go バイナリを `-mcp` で起動する。各ツール呼び出しで `tmux_session` の完全な名前またはセッション ID（例 `$0`）から現在の `NVIM_PID` を引き直し、37125 の `POST /rpc` で対象の Neovim の Lua を呼ぶ。対象を特定できない操作はツールエラーになる。一覧取得の `nvim_instances` は全登録を返し、一致する PID があるときだけ `current: true` を付ける。公開する12ツールの引数と戻り値は [tools.json](tools.json) にある。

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
- Lua は Go が作るユーザー専用の Unix ソケット `$XDG_RUNTIME_DIR/nvim-proxy-<uid>/<port>.sock` に MessagePack-RPC で接続する。両プロセスで同じ `XDG_RUNTIME_DIR` を使う。未設定時は `/tmp` を使う。Go は `nvim_get_api_info` でチャネル ID を、`getpid()` で PID を取得して初めて登録する。同じ PID が再登録されたら新しい接続を採用し、古い接続を閉じる。旧 HTTP 登録口の `POST /register` は 410 を返す。
- zsh は同じディレクトリの `<port>.http.sock` に HTTP で接続し、`NVIM_PID` で Neovim を指定する。`GET /env` はクエリの `name`（繰り返し可）と `names`（カンマ区切り）、`POST /env` はさらに JSON の `{"names":["EDITOR","VISUAL"]}` を受け取り、指定された変数のうち値があるものを返す。ループバック TCP で取得できるのは `GUISE_ADDRESS`・`EDITOR`・`VISUAL` の3つ。ほかの変数の取得にはユーザー専用のソケットを使う。
- `POST /notify` は `{"event":"..."}` を受け取って対象の Neovim の `User` イベントを発火する。zsh はコマンドの終了コードと履歴のコマンド文字列（パディングなしの Base64url）を送る。
- Go は登録した接続で `getreg()` と `setreg()` を呼ぶ。`POST /setreg` は `{"register":"a","value":"..."}` を受け取り、改行を含む文字列を文字単位のレジスタとして書き込む。JSON 本文の上限は 64 MiB。
- `POST /scratch` は文字列の `text` と任意の `kind`・`format`・`pane`・`cwd`・`title` を受け取る。JSON 本文の上限は 64 MiB。表示とフォーカス移動は Neovim の既存の Lua モジュールが行う。
- `POST /dirty-bufs` は絶対パスの `dir` を受け取る。`git status` は `mode: "status"` で対象ディレクトリ配下の未保存ファイルを取得する。端末からの `git commit` は、未保存ファイルがあると同じセッションの Neovim に一覧を表示する。5秒以内に `y` で続行、`n`・Esc・無応答でコミットを中止する。
- `$EDITOR` の編集終了を待つ処理は vim-guise が担当する。tmux の別ペインから `git commit` を実行すると、Neovim の最後のウインドウが空でも、コミットメッセージを `:wq` で閉じて元のウインドウに戻れる。この時点で Git がコミットを続行する。DocBase・Inkdrop の API 呼び出しと認証情報のキャッシュは各 Neovim の担当範囲にある。

### 要求と通知

Go と Lua は同じチャネルを双方向に使う。1回の要求と応答は MessagePack-RPC のリクエスト ID で対応付ける。入れ子の要求は内側から応答を返す。Go の受信ループはハンドラーと独立しているので、Lua の要求を処理する Go ハンドラーから同じ Neovim に短い確認要求を返せる。一方向の通知には RPC の応答がない。たとえば Lua の `vim.rpcnotify` は通知を送った時点で戻る。HTTP の `POST /notify` は別で、対象の Neovim が `User` イベントを処理した後に HTTP の応答を返す。

人の入力を待つ操作では、Lua が確認ウィンドウを開いてすぐに `pending` を返す。Git の確認では Go が操作ごとに ID を発行し、Lua は結果を `dirty_bufs_choice(id, allow)` で元のチャネルに通知する。Go はその接続の待機中の ID に対する最初の回答だけを受理する。待機中も同じ Neovim への別の照会は進む。確認ウィンドウは各 Neovim で1つまでで、表示中に別のコミット確認が来た場合は後者を見送る。

MCP の `Mcp-Session-Id` は MCP クライアントとの接続を識別する。1つの MCP セッションからツールごとに異なる tmux セッションを指定できる。MCP セッションを `DELETE` で終了しても、各 Neovim の登録は維持される。

### 切断とキャンセル

| 条件 | 動作 |
| --- | --- |
| Neovim が通常終了 | Lua は再接続タイマーを止めてチャネルを閉じる。tmux のペインとセッションでは、それぞれ自分の PID が残っている場合だけ登録を消す。 |
| Neovim の強制終了・チャネル切断 | Go はその接続の待機を終了して登録を消す。古い接続の終了処理は同じ PID に張られた新しい接続を保持する。強制終了時には tmux に古い PID が残る場合がある。未登録の PID を指定した HTTP 操作は 404 になる。 |
| RPC の無応答 | 通常の RPC は1.5秒、MCP ツール実行は1分で当該チャネルを閉じる。そこで進行中の RPC は失敗し、HTTP で応答できる場合は 502 を返す。他の Neovim は自分のチャネルを使い続ける。 |
| Go の再起動 | 各 Neovim は2秒間隔で接続を確認し、新しい Go プロセスに登録し直す。RPC のタイムアウトで切断された場合も同じ手順で復帰する。 |
| HTTP クライアントが途中終了 | Git の確認待ちは取り消し、対象 ID のウィンドウを閉じる。Go とも切断された場合は Lua 側の5秒タイマーで閉じる。すでに Neovim へ送った編集・保存などの処理は実行済みの場合がある。プロキシによる自動再送や取り消しは行わない。 |

Git フックは登録済みの Neovim が `ok` を返したときにコミットを続行する。確認の拒否・期限切れ・通信エラーでは中止する。フックの開始時点で対象 PID が未登録（HTTP 404）の場合は、従来どおりエディタによる確認を省略する。

### 互換性の確認

HTTP は下記の結合テストで既存クライアントと両サービスを組み合わせ、MCP は `initialize` で合意したバージョン、`tools/list` の引数・戻り値スキーマ、全12ツールの実行結果を確認する。Neovim と Go の間は標準の MessagePack-RPC と上記の通知を使い、独自のバージョン交渉は設けていない。更新中は起動済みの Lua と新しい Go が接続し得るため、通知名・引数や既存ルートの形式を変える場合は旧形式も受けられる移行期間を設ける。

`dotfiles-tool/` で `go test -race ./nvim-proxy` を実行すると、実際の Neovim で同一 PID の接続の交代と同一チャネルの Lua → Go → Lua の要求・応答を検証できる。入れ子の試験に使うメソッドはテスト内だけで登録する。

回帰テストは dotfiles のルートで `python3 nvim/tests/nvim_proxy_tmux_test.py` を実行する。Go、Neovim、tmux、zsh、jq、curl を使う。

tmux の別ペインで実行した Git が `:wq` でコミットを完了することは `python3 nvim/tests/guise_commit_test.py` で検証する。vim-guise を lazy.nvim の既定ディレクトリ以外に置いた場合は `NVIM_GUISE_PATH` にそのパスを指定する。

固定ポートと通常の起動順序の回帰テストは `python3 nvim/tests/nvim_proxy_session_test.py` で実行する。一時ディレクトリに生成した2つの Go サービスと、Denops を含まない Neovim を起動する。MCP の初期化・12ツール・セッション終了と Git フックの動作を確認する。Linux で実サービスがポートを使用中なら、依存取得後に `unshare -Urn sh -c 'ip link set lo up && exec python3 nvim/tests/nvim_proxy_session_test.py'` でネットワークを隔離して実行できる。

サービス管理のエラー時の動作は `nvim --headless -u NONE -i NONE -l nvim/tests/nvim_proxy_lifecycle_test.lua` で検証する。一時ディレクトリと systemd・launchd のテスト用コマンドを使う。
