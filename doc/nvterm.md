# WSL で Neovim の内蔵端末を試す

Windows Terminal の既定「1. Neovim / Ubuntu」は、WSL のホームで `/bin/zsh -lic "exec nvim"` を実行し、`main` の `~/.config/nvim` を使う。通常プロファイルで以前の tmux 連携用 nvim-proxy を使っていた場合は、この Neovim で一度 `:NvimProxyUpdate` を実行すると Codex が親の Neovim に接続できる。

検証用の「Neovim :terminal / Ubuntu」は `nvim-terminal` worktree の `dotfiles-tool/bin/nvterm` を起動する。両方のタブを同時に開ける。

## 試し方

1. ノーマルモードで `t<Tab>` を押すと、新しいタブでシェルに入力できる。`tx` は横分割、`tv` は縦分割。`tcx` と `tcv` は開いているファイルのディレクトリで起動する。
2. 端末入力中も `Ctrl-W` に続けて `h/j/k/l` で隣のウインドウへ移れる。`Ctrl-Q Ctrl-W` または `Ctrl-W Ctrl-W` で panedit に入り、`v/s` で縦・横分割、`u` で親を選択、`f` で入れ替え、`r` で回転、`q` で終了する。
3. Claude などを分割で使っているときは `Ctrl-\ Ctrl-n` → `:tab split` で同じ端末を一時的に全面表示できる。`:tabclose` で元の分割に戻る。`:hide` で隠した端末は `<leader>fb` のバッファ一覧から選び、`i` で入力を再開する。

## 検証用プロファイルの構成

- 実行ファイルは `~/.local/opt/nvterm/bin/nvim`。公式 nightly の Linux 用 tarball は `bin` と `share` を同じインストール先に展開する。
- `NVIM_APPNAME=nvterm`。`~/.config/nvterm` はこの worktree の `nvim/` を指すシンボリックリンク。プラグイン・ShaDa・キャッシュはそれぞれの XDG ディレクトリの `nvterm/` に入る。実際の場所は `:echo stdpath('config')` などで確認できる。
- 内蔵端末の zsh は同じ worktree の `zsh/` を使う。Git、Claude、Codex の認証や履歴は普段の HOME を使う。
- 初回はこのプロファイルの Neovim で `:NvimProxyInstall` を実行する。Git と Codex は専用のサービス（HTTP 37225、MCP 37226）を介し、内蔵端末の親 Neovim に接続する。`:NvimProxyStatus` で稼働状態とエディタの PID を確認できる。
- Windows Terminal の追加プロファイルは `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\kyoh86-nvterm\profile.json`。普段のプロファイルと同じ WSL ディストリビューションで、`--cd ~ --exec /bin/zsh -lic "exec /path/to/worktree/dotfiles-tool/bin/nvterm"` を使う。
