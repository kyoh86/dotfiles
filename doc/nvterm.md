# WSL で Neovim の内蔵端末を試す

Windows Terminal の「Neovim :terminal / Ubuntu」は `nvim-terminal` worktree の `dotfiles-tool/bin/nvterm` を起動する。「1. Neovim / Ubuntu」は普段の tmux セッションを起動する。両方のタブを同時に開ける。

## 試し方

1. 検証側の Neovim で `:tabnew | terminal` を実行し、シェルで `claude` を起動する。
2. `Ctrl-\`、`Ctrl-n` の順に押すと端末ノーマルモードになる。`gT` で元のタブに戻って編集できる。`gt` で端末タブに戻り、`i` で入力を再開する。
3. 端末ノーマルモードで `:vsplit` を使うと幅を変えて描画を比較できる。`:only` で同じタブの端末を全面に戻す。

## プロファイルの構成

- 実行ファイルは `~/.local/opt/nvterm/bin/nvim`。公式 nightly の Linux 用 tarball は `bin` と `share` を同じインストール先に展開する。
- `NVIM_APPNAME=nvterm`。`~/.config/nvterm` はこの worktree の `nvim/` を指すシンボリックリンク。プラグイン・ShaDa・キャッシュはそれぞれの XDG ディレクトリの `nvterm/` に入る。実際の場所は `:echo stdpath('config')` などで確認できる。
- zsh、Git、Claude は普段の HOME と XDG 設定を使う。このプロファイルの Neovim は共有 nvim-proxy に登録しない。
- Windows Terminal の追加プロファイルは `%LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\kyoh86-nvterm\profile.json`。普段のプロファイルと同じ WSL ディストリビューションで、`--cd ~ --exec /bin/zsh -lic "exec /path/to/worktree/dotfiles-tool/bin/nvterm"` を使う。
